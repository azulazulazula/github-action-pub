"""Report the Fixdepoy change-set type and validate templates and optionally deploy one selected test component."""

import argparse
import json
import re
from pathlib import Path
import subprocess
import sys


def load_stacks(manifest: Path, prefix: str) -> dict[str, list[tuple[str, Path]]]:
    stacks: dict[str, list[tuple[str, Path]]] = {}
    names: set[str] = set()
    in_stacks = False
    for line_number, raw_line in enumerate(manifest.read_text(encoding="utf-8").splitlines(), start=1):
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("[") and line.endswith("]"):
            in_stacks = line == "[stacks]"
            continue
        if not in_stacks:
            continue
        fields = [field.strip() for field in line.split("|")]
        if len(fields) != 4 or not all(fields):
            raise ValueError(f"{manifest}:{line_number}: expected four nonempty stack fields")
        component, suffix, template, _ = fields
        reference = component if suffix == "-" else f"{component}/{suffix}"
        if not re.fullmatch(r"[A-Z][A-Z0-9]*(?:/[a-z0-9]+(?:-[a-z0-9]+)*)?", reference):
            raise ValueError(f"{manifest}:{line_number}: invalid stack reference {reference}")
        name = prefix + reference.lower().replace("/", "-")
        if name in names:
            raise ValueError(f"{manifest}:{line_number}: duplicate stack {name}")
        names.add(name)
        stacks.setdefault(component, []).append((name, Path(template)))
    return stacks


def stack_status(name: str) -> str:
    result = subprocess.run(
        ["aws", "cloudformation", "describe-stacks", "--stack-name", name,
         "--query", "Stacks[0].StackStatus", "--output", "text", "--no-cli-pager"],
        capture_output=True, text=True,
    )
    if result.returncode:
        message = result.stderr.strip()
        if "ValidationError" in message and f"Stack with id {name} does not exist" in message:
            return "NOT_FOUND"
        raise RuntimeError(message or f"{name}: describe-stacks exited {result.returncode}")
    status = result.stdout.strip()
    if status in {"", "None"}:
        raise ValueError(f"{name}: スタックの状態を取得できません。")
    return status


def load_parameters(path: Path) -> dict[str, str]:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return {}
    except json.JSONDecodeError as error:
        raise ValueError(f"{path}: invalid JSON at line {error.lineno}, column {error.colno}") from error
    if not isinstance(data, dict) or not all(isinstance(value, str) for value in data.values()):
        raise ValueError(f"{path}: expected a JSON object with string values")
    return data


def validate_template(template: Path) -> set[str]:
    result = subprocess.check_output(
        ["aws", "cloudformation", "validate-template", "--template-body",
         f"file://{template.as_posix()}", "--query", "Parameters[].ParameterKey", "--output", "json", "--no-cli-pager"],
        text=True,
    )
    return set(json.loads(result) or [])


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest", type=Path, required=True)
    parser.add_argument("--trigger-root", type=Path, required=True)
    parser.add_argument("--template-root", type=Path, required=True)
    parser.add_argument("--stack-prefix", required=True)
    parser.add_argument("--parameters-dir", type=Path, required=True)
    parser.add_argument("--apply-s3test", action="store_true")
    args = parser.parse_args()

    try:
        if not args.parameters_dir.is_dir():
            raise ValueError(f"parameters directory does not exist: {args.parameters_dir}")
        stacks = load_stacks(args.manifest, args.stack_prefix)
        components = sys.stdin.read().splitlines()
        if args.apply_s3test and components != ["S3TEST"]:
            raise ValueError("the apply test requires exactly one component: S3TEST")
        deployments: list[list[str]] = []
        for component in components:
            print(f"対象: {(args.trigger_root / f'{component}.yaml').as_posix()}", flush=True)
            if component not in stacks:
                raise ValueError(f"{args.manifest}: no stacks defined for {component}")
            parameter_file = args.parameters_dir / f"{component}.json"
            parameters = load_parameters(parameter_file)
            unmatched = set(parameters)
            for name, template in stacks[component]:
                if (
                    not any(template.is_relative_to(root) for root in (args.trigger_root, args.template_root))
                    or ".." in template.parts
                    or template.suffix not in {".yml", ".yaml"}
                    or not template.is_file()
                ):
                    raise ValueError(f"{args.manifest}: invalid CloudFormation template {template}")
                status = stack_status(name)
                operation = "CREATE" if status in {"NOT_FOUND", "REVIEW_IN_PROGRESS"} else "UPDATE"
                print(f"予定: {operation} {name} (状態: {status}, テンプレート: {template})", flush=True)
                keys = validate_template(template)
                unmatched.difference_update(keys)
                if args.apply_s3test:
                    if stacks[component] != [(args.stack_prefix + "s3test", args.trigger_root / "S3TEST.yaml")]:
                        raise ValueError("the apply test requires the dedicated S3TEST stack and template")
                    command = [
                        "aws", "cloudformation", "deploy", "--stack-name", name,
                        "--template-file", template.as_posix(), "--no-fail-on-empty-changeset", "--no-cli-pager",
                    ]
                    overrides = [f"{key}={value}" for key, value in parameters.items() if key in keys]
                    if overrides:
                        command.extend(["--parameter-overrides", *overrides])
                    deployments.append(command)
            if unmatched:
                raise ValueError(f"{parameter_file}: undefined parameters: {', '.join(sorted(unmatched))}")
            print(f"入力パラメーター: {', '.join(sorted(parameters)) or 'なし'}", flush=True)
        for command in deployments:
            print(f"適用: {command[4]}", flush=True)
            subprocess.run(command, check=True)
    except subprocess.CalledProcessError as error:
        print(f"Fixdepoy: AWS CLI が終了コード {error.returncode} で失敗しました。", file=sys.stderr)
        return 1
    except (OSError, RuntimeError, ValueError) as error:
        print(f"Fixdepoy failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
