"""Plan and apply operator-approved CloudFormation stack cleanup."""

import argparse
import json
import os
import re
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory


def aws(region, *args):
    result = subprocess.run(
        ["aws", *args, "--region", region, "--output", "json", "--no-cli-pager"],
        capture_output=True,
        text=True,
    )
    if result.returncode:
        raise RuntimeError(result.stderr.strip() or f"AWS CLI exited {result.returncode}")
    return json.loads(result.stdout) if result.stdout.strip() else None


def live_stacks(region):
    return aws(
        region, "cloudformation", "list-stacks",
        "--query", "StackSummaries[?StackStatus != `DELETE_COMPLETE`]",
    )


def make_plan(path, list_path):
    region = os.environ["AWS_REGION"]
    targets = listed_stacks(region, list_path)
    plan = {region: targets} if targets else {}
    path.write_text(json.dumps(plan), encoding="utf-8")
    with Path(os.environ["GITHUB_OUTPUT"]).open("a", encoding="utf-8") as output:
        print(f"has_stacks={str(bool(plan)).lower()}", file=output)
    with Path(os.environ["GITHUB_STEP_SUMMARY"]).open("a", encoding="utf-8") as summary:
        print("## 削除対象スタック", file=summary)
        if not plan:
            print("対象なし", file=summary)
        for region, stacks in plan.items():
            for stack in stacks:
                line = f"- {region} / {stack['StackName']} / {stack['StackStatus']} / `{stack['StackId']}`"
                print(line)
                print(line, file=summary)


def has_unapproved_descendant(stack_id, stacks, approved_ids):
    for stack in stacks:
        if stack.get("ParentId") == stack_id and (
            stack["StackId"] not in approved_ids
            or has_unapproved_descendant(stack["StackId"], stacks, approved_ids)
        ):
            return True
    return False


def delete_stack(region, stack):
    stack_id = stack["StackId"]
    if stack["StackStatus"] != "DELETE_IN_PROGRESS":
        aws(region, "cloudformation", "delete-stack", "--stack-name", stack_id, "--deletion-mode", "STANDARD")
    aws(region, "cloudformation", "wait", "stack-delete-complete", "--stack-name", stack_id)


def apply_plan(path):
    plan = json.loads(path.read_text(encoding="utf-8"))
    remaining = []
    for region, approved_stacks in plan.items():
        order = {stack["StackId"]: index for index, stack in enumerate(approved_stacks)}
        approved_ids = set(order)
        stacks = live_stacks(region)
        while pending := [stack for stack in stacks if stack["StackId"] in approved_ids]:
            all_ids = {stack["StackId"] for stack in stacks}
            pending_ids = {stack["StackId"] for stack in pending}
            for stack in sorted(pending, key=lambda item: order[item["StackId"]]):
                stack_id = stack["StackId"]
                if stack.get("ParentId") in all_ids:
                    continue  # Nested stacks are deleted with their parent.
                if has_unapproved_descendant(stack_id, live_stacks(region), approved_ids):
                    print(f"Blocked by an unapproved nested stack: {stack_id}", file=sys.stderr)
                    continue
                try:
                    print(f"Deleting approved stack {stack_id}", flush=True)
                    delete_stack(region, stack)
                except RuntimeError as error:
                    print(f"{stack_id}: {error}", file=sys.stderr)
                    try:
                        events = aws(
                            region, "cloudformation", "describe-stack-events", "--stack-name", stack_id,
                            "--query", "StackEvents[?ResourceStatus==`DELETE_FAILED`] | [:5].[LogicalResourceId,ResourceStatusReason]",
                        )
                        if events:
                            print(json.dumps(events, ensure_ascii=False), file=sys.stderr)
                    except RuntimeError as event_error:
                        print(event_error, file=sys.stderr)
            stacks = live_stacks(region)
            # Retry dependencies only while the run is making progress.
            if not pending_ids - {stack["StackId"] for stack in stacks}:
                break
        remaining.extend(stack["StackId"] for stack in stacks if stack["StackId"] in approved_ids)
    if remaining:
        print("Approved stacks still present:\n" + "\n".join(remaining), file=sys.stderr)
        return 1
    print("All approved stacks have been deleted or are already absent.")
    return 0


def listed_stacks(region, path):
    names = [line.partition("#")[0].strip() for line in path.read_text(encoding="utf-8-sig").splitlines()]
    names = [name for name in names if name]
    if len(set(names)) != len(names) or any(
        not re.fullmatch(r"eiei-mun-[a-zA-Z0-9-]+(?:-\{timestamp\})?", name) for name in names
    ):
        raise RuntimeError("delete_list.txt contains an invalid or duplicate stack name.")

    inventory = sorted(live_stacks(region), key=lambda stack: stack["CreationTime"], reverse=True)
    targets = {}
    for name in names:
        pattern = re.escape(name).replace(r"\{timestamp\}", r"[0-9]{14}")
        for stack in inventory:
            if re.fullmatch(pattern, stack["StackName"]):
                targets.setdefault(stack["StackId"], stack)
    return list(targets.values())


def delete_listed_stacks(path):
    region = os.environ["AWS_REGION"]
    targets = listed_stacks(region, path)
    with TemporaryDirectory() as directory:
        snapshot = Path(directory, "cleanup-plan.json")
        snapshot.write_text(json.dumps({region: targets}), encoding="utf-8")
        return apply_plan(snapshot)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("phase", choices=["plan", "apply", "manual"])
    parser.add_argument("file", type=Path)
    args = parser.parse_args()
    if args.phase == "plan":
        make_plan(args.file, Path("delete_list.txt"))
        return 0
    if args.phase == "manual":
        return delete_listed_stacks(args.file)
    return apply_plan(args.file)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except RuntimeError as error:
        print(error, file=sys.stderr)
        sys.exit(1)
