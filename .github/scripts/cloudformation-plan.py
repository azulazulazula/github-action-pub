"""Resolve the deployment plan and CloudFormation CLI parameters."""

from __future__ import annotations

import argparse
import json
import os
import re
from pathlib import Path
import subprocess
import sys


def aws(*args: str, service: str = "cloudformation"):
    result = subprocess.run(
        ["aws", service, *args, "--output", "json", "--no-cli-pager"],
        capture_output=True,
        text=True,
    )
    if result.returncode:
        raise RuntimeError(result.stderr.strip() or f"AWS CLI exited {result.returncode}")
    return json.loads(result.stdout) if result.stdout.strip() else None


def find_stack(name: str):
    try:
        return aws("describe-stacks", "--stack-name", name)["Stacks"][0]
    except RuntimeError as error:
        message = str(error)
        if "ValidationError" in message and f"Stack with id {name} does not exist" in message:
            return None
        raise


def manifest_rows(manifest: Path, section: str):
    current = None
    for line_number, raw_line in enumerate(manifest.read_text(encoding="utf-8").splitlines(), start=1):
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("[") and line.endswith("]"):
            current = line
        elif current == section:
            yield line_number, [field.strip() for field in line.split("|")]


def stack_name(reference: str) -> str:
    if not re.fullmatch(r"[A-Z][A-Z0-9]*(?:/[a-z0-9]+(?:-[a-z0-9]+)*)?", reference):
        raise ValueError(f"Invalid stack reference: {reference}")
    return "eiei-mun-" + reference.lower().replace("/", "-")


def deployment_plan(manifest: Path, service: str) -> dict:
    stacks = []
    seen = set()
    config = None
    for line_number, fields in manifest_rows(manifest, "[stacks]"):
        if len(fields) != 6 or not all(fields):
            raise ValueError(f"{manifest}:{line_number}: expected six nonempty fields")
        owner, suffix, template, capability, role, group = fields
        reference = owner if suffix == "-" else f"{owner}/{suffix}"
        name = stack_name(reference)
        if name in seen:
            raise ValueError(f"{manifest}:{line_number}: duplicate stack {name}")
        seen.add(name)
        if owner != service:
            continue
        path = Path(template)
        if (
            not path.is_relative_to(".github/workflows/cfm")
            or ".." in path.parts
            or path.suffix not in {".yml", ".yaml"}
            or not path.is_file()
        ):
            raise ValueError(f"{manifest}:{line_number}: invalid CloudFormation template {template}")
        if capability not in {"-", "CAPABILITY_NAMED_IAM"}:
            raise ValueError(f"{manifest}:{line_number}: unsupported capability {capability}")
        row_config = (role, group)
        if config is not None and config != row_config:
            raise ValueError(f"{manifest}:{line_number}: one role and concurrency group are required per service")
        config = row_config
        stacks.append({"name": name, "template": template, "capability": capability})
    if config is None:
        raise ValueError(f"{manifest}: no stacks defined for {service}")
    return {"role": config[0], "group": config[1], "stacks": stacks}


def resolve_parameters(manifest: Path, name: str, creating: bool) -> dict[str, str]:
    desired = {}
    seen = set()
    stack_outputs = {}
    for line_number, fields in manifest_rows(manifest, "[parameters]"):
        if len(fields) != 5 or not all(fields):
            raise ValueError(f"{manifest}:{line_number}: expected five nonempty fields")
        stack, parameter, source, setting, phase = fields
        if phase not in {"all", "create"} or source not in {"stack-output", "env", "literal", "latest-ec2-image"}:
            raise ValueError(f"{manifest}:{line_number}: invalid source or phase")
        stack = stack_name(stack)
        identity = (stack, parameter)
        if identity in seen:
            raise ValueError(f"{manifest}:{line_number}: duplicate parameter for {stack}: {parameter}")
        seen.add(identity)
        if stack != name or (phase == "create" and not creating):
            continue

        match source:
            case "stack-output":
                origin, separator, output = setting.partition(":")
                if not separator or not origin or not output:
                    raise ValueError(f"{manifest}:{line_number}: expected service[/suffix]:output")
                origin = stack_name(origin)
                if origin not in stack_outputs:
                    upstream = find_stack(origin)
                    if upstream is None or upstream["StackStatus"] not in {
                        "CREATE_COMPLETE", "UPDATE_COMPLETE", "UPDATE_ROLLBACK_COMPLETE",
                        "IMPORT_COMPLETE", "IMPORT_ROLLBACK_COMPLETE",
                    }:
                        raise RuntimeError(f"Parameter source stack is not ready: {origin}")
                    stack_outputs[origin] = {
                        item["OutputKey"]: item["OutputValue"] for item in upstream.get("Outputs", [])
                    }
                value = stack_outputs[origin].get(output)
            case "env":
                value = os.environ.get(setting)
            case "literal":
                value = setting
            case "latest-ec2-image":
                image = json.loads(setting)
                value = aws(
                    "describe-images", "--owners", *image["owners"],
                    "--filters", json.dumps(image["filters"]),
                    "--query", "sort_by(Images,&CreationDate)[-1].ImageId", service="ec2",
                )
                if not isinstance(value, str) or not value.startswith("ami-"):
                    raise RuntimeError(f"{name}: AMI matching the configured filters was not found")
        if not isinstance(value, str) or not value or value in {"None", "null"}:
            raise RuntimeError(f"{name}: no value for {parameter} from {source} ({setting})")
        desired[parameter] = value
    return desired


def stack_parameters(name: str, template: str, overrides: list[str], manifest: Path, stack):
    desired = resolve_parameters(manifest, name, stack is None)
    explicit = {}
    for override in overrides:
        key, separator, value = override.partition("=")
        if not key or not separator or key in explicit:
            raise ValueError(f"Invalid or duplicate stack parameter: {key}")
        explicit[key] = value
    desired.update(explicit)

    body = f"file://{template}"
    schema = aws("validate-template", "--template-body", body)
    template_keys = {parameter["ParameterKey"] for parameter in schema.get("Parameters", [])}
    unknown_keys = desired.keys() - template_keys
    if unknown_keys:
        raise ValueError(f"Parameters not declared in {template}: {', '.join(sorted(unknown_keys))}")

    parameters = [{"ParameterKey": key, "ParameterValue": value} for key, value in desired.items()]
    if stack is not None:
        previous = {parameter["ParameterKey"] for parameter in stack.get("Parameters", [])}
        parameters.extend(
            {"ParameterKey": key, "UsePreviousValue": True}
            for key in sorted((previous & template_keys) - desired.keys())
        )

    return parameters


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("stack", nargs="?")
    parser.add_argument("template", nargs="?")
    parser.add_argument("--plan-service")
    parser.add_argument("--parameters", nargs="*", default=[])
    parser.add_argument("--manifest", type=Path, required=True)
    args = parser.parse_args()
    try:
        if args.plan_service:
            if args.stack or args.template or args.parameters:
                parser.error("--plan-service requires --manifest and no stack or template")
            print(json.dumps(deployment_plan(args.manifest, args.plan_service)))
            return 0
        if not args.stack or not args.template:
            parser.error("parameter generation requires a stack and a template")
        stack = json.load(sys.stdin)
        print(json.dumps(stack_parameters(args.stack, args.template, args.parameters, args.manifest, stack)))
    except (OSError, RuntimeError, ValueError) as error:
        print(error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
