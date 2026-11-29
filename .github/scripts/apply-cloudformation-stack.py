"""Create or update a CloudFormation stack and wait for AWS to confirm success."""

from __future__ import annotations

import argparse
import json
import subprocess
import sys


def aws(*args: str):
    result = subprocess.run(
        ["aws", "cloudformation", *args, "--output", "json", "--no-cli-pager"],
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


def apply_stack(name: str, template: str, overrides: list[str], capability: str | None):
    desired = {}
    for override in overrides:
        key, separator, value = override.partition("=")
        if not key or not separator or key in desired:
            raise ValueError(f"Invalid or duplicate stack parameter: {key}")
        desired[key] = value

    body = f"file://{template}"
    schema = aws("validate-template", "--template-body", body)
    template_keys = {parameter["ParameterKey"] for parameter in schema.get("Parameters", [])}
    unknown_keys = desired.keys() - template_keys
    if unknown_keys:
        raise ValueError(f"Parameters not declared in {template}: {', '.join(sorted(unknown_keys))}")

    stack = find_stack(name)
    parameters = [{"ParameterKey": key, "ParameterValue": value} for key, value in desired.items()]
    if stack is None:
        operation = "create-stack"
        waiter = "stack-create-complete"
        success = "CREATE_COMPLETE"
    else:
        if stack["StackStatus"] == "REVIEW_IN_PROGRESS":
            raise RuntimeError(f"{name} is an unexecuted Change Set placeholder. Review it before retrying.")
        operation = "update-stack"
        waiter = "stack-update-complete"
        success = "UPDATE_COMPLETE"
        previous = {parameter["ParameterKey"] for parameter in stack.get("Parameters", [])}
        parameters.extend(
            {"ParameterKey": key, "UsePreviousValue": True}
            for key in sorted((previous & template_keys) - desired.keys())
        )

    args = [operation, "--stack-name", name, "--template-body", body]
    if parameters:
        args.extend(["--parameters", json.dumps(parameters)])
    if capability:
        args.extend(["--capabilities", capability])

    print(f"{name}: {operation}", flush=True)
    try:
        result = aws(*args)
    except RuntimeError as error:
        if operation == "update-stack" and "ValidationError" in str(error) and "No updates are to be performed" in str(error):
            print(f"{name}: no changes")
            return
        raise

    stack_id = result["StackId"]
    try:
        aws("wait", waiter, "--stack-name", stack_id)
    except RuntimeError:
        try:
            events = aws(
                "describe-stack-events", "--stack-name", stack_id,
                "--query", "StackEvents[?ends_with(ResourceStatus, `_FAILED`)] | [:10].[Timestamp,LogicalResourceId,ResourceStatusReason]",
            )
            if events:
                print(json.dumps(events, ensure_ascii=False), file=sys.stderr)
        except RuntimeError as diagnostics_error:
            print(diagnostics_error, file=sys.stderr)
        raise

    print(f"{name}: {success}")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("stack")
    parser.add_argument("template")
    parser.add_argument("--parameters", nargs="*", default=[])
    parser.add_argument("--capability", choices=["CAPABILITY_NAMED_IAM"])
    args = parser.parse_args()
    try:
        apply_stack(args.stack, args.template, args.parameters, args.capability)
    except (RuntimeError, ValueError) as error:
        print(error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
