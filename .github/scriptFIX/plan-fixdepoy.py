#!/usr/bin/env python3
"""Select changed CloudFormation components and Lambda source in dependency order."""

import argparse
import json
from graphlib import TopologicalSorter
import re
from pathlib import Path
import subprocess
import sys



ROOT = Path(".github/workflows/cfnFIX")
LAMBDA_SOURCE = Path("Fixsrc/lambda")


def deployment_order(before: str, after: str) -> list[str]:
    manifest = ROOT / "dependency.json"
    config = json.loads(manifest.read_text(encoding="utf-8"))
    components = config.get("components") if isinstance(config, dict) else None
    if not isinstance(components, dict) or not components:
        raise ValueError("dependency.json must define a nonempty components mapping")

    graph = {}
    paths = {}
    for name, settings in components.items():
        if not isinstance(name, str) or not re.fullmatch(r"[A-Za-z][A-Za-z0-9-]*", name):
            raise ValueError(f"Invalid component name: {name!r}")
        dependencies = settings.get("depends_on") if isinstance(settings, dict) else None
        if not isinstance(dependencies, list) or any(
            not isinstance(item, str) or item not in components for item in dependencies
        ):
            raise ValueError(f"{name}: depends_on must list known components")
        graph[name] = dependencies
        paths[(ROOT / f"{name}.yaml").as_posix()] = name

    ordered = list(TopologicalSorter(graph).static_order())
    if before == "0" * 40:
        before = subprocess.check_output(
            ["git", "hash-object", "-t", "tree", "--stdin"], input=b""
        ).decode().strip()

    changed = subprocess.check_output(
        ["git", "diff", "--name-only", "--no-renames", "-z", before, after, "--",
         ROOT.as_posix(), LAMBDA_SOURCE.as_posix()]
    ).decode("utf-8").split("\0")
    selected = {paths[path] for path in changed if path in paths}
    if "Lambda" in graph and any(path.startswith(f"{LAMBDA_SOURCE.as_posix()}/") for path in changed):
        selected.add("Lambda")
    unknown = [
        path for path in changed
        if path.startswith(f"{ROOT.as_posix()}/")
        and path != manifest.as_posix() and path not in paths and Path(path).is_file()
    ]
    if unknown:
        raise ValueError(f"Changed paths missing from dependency.json: {', '.join(unknown)}")
    return [name for name in ordered if name in selected]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before")
    parser.add_argument("after")
    args = parser.parse_args()
    try:
        for component in deployment_order(args.before, args.after):
            print(component)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        print(f"Fixdepoy plan failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
