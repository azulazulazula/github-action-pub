#!/usr/bin/env bash
set -euo pipefail
export AWS_PAGER=""
export AWS_CLI_AUTO_PROMPT=off

manifest=depend.txt
if [[ -f depend2.txt ]]; then manifest=depend2.txt; fi

apply_stack() (
  stack=$1
  template=$2
  capability=$3
  shift 3
  error_log=$(mktemp)
  trap 'rm -f -- "$error_log"' EXIT
  if current=$(aws cloudformation describe-stacks --stack-name "$stack" \
    --query 'Stacks[0]' --output json 2>"$error_log"); then
    status=$(jq -er '.StackStatus' <<<"$current")
    if [[ $status == REVIEW_IN_PROGRESS ]]; then
      echo "$stack has an unexecuted change set. Review it before retrying." >&2
      exit 1
    fi
    operation=update-stack
    waiter=stack-update-complete
    success=UPDATE_COMPLETE
  elif grep -Fq ValidationError "$error_log" && grep -Fq "Stack with id $stack does not exist" "$error_log"; then
    current=null
    operation=create-stack
    waiter=stack-create-complete
    success=CREATE_COMPLETE
  else
    cat "$error_log" >&2
    exit 1
  fi
  parameters=$(python3 .github/scripts/cloudformation-plan.py "$stack" "$template" \
    --manifest "$manifest" --parameters "$@" <<<"$current")
  token="gha-${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-1}-$(cat /proc/sys/kernel/random/uuid)"
  args=(--stack-name "$stack" --template-body "file://$template" --client-request-token "$token")
  if [[ $parameters != '[]' ]]; then
    args+=(--parameters "$parameters")
  fi
  if [[ $capability != '-' ]]; then
    args+=(--capabilities "$capability")
  fi
  echo "$stack: $operation"
  if stack_id=$(aws cloudformation "$operation" "${args[@]}" --query StackId --output text 2>"$error_log"); then
    :
  elif [[ $operation == update-stack ]] && grep -Fq ValidationError "$error_log" && grep -Fq "No updates are to be performed" "$error_log"; then
    echo "$stack: no changes"
    exit 0
  else
    cat "$error_log" >&2
    exit 1
  fi
  if [[ -z $stack_id || $stack_id == None ]]; then
    echo "$stack: AWS did not return a StackId" >&2
    exit 1
  fi
  if ! aws cloudformation wait "$waiter" --stack-name "$stack_id"; then
    echo "$stack: failure events for $token" >&2
    aws cloudformation describe-stack-events --stack-name "$stack_id" --output json \
      --query "reverse(StackEvents[?ClientRequestToken=='$token' && ends_with(ResourceStatus, '_FAILED')]).[Timestamp,LogicalResourceId,ResourceStatusReason]" >&2 || true
    exit 1
  fi
  echo "$stack: $success"
)

jq -er '.[] | [.name, .template, .capability] | @tsv' <<<"$STACK_PLAN" > "$RUNNER_TEMP/stack-plan.tsv"
while IFS=$'\t' read -r stack template capability; do
  if [[ -f .github/scripts/cloudformation-plan.py ]]; then
    apply_stack "$stack" "$template" "$capability"
  else
    # The selected main commit predates cloudformation-plan.py.
    options=()
    if [[ "$capability" != "-" ]]; then
      options+=(--capability "$capability")
    fi
    python3 .github/scripts/apply-cloudformation-stack.py "$stack" "$template" \
      --manifest "$manifest" "${options[@]}"
  fi
done < "$RUNNER_TEMP/stack-plan.tsv"
