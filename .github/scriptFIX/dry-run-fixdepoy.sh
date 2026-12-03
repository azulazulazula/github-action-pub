#!/usr/bin/env bash
set -euo pipefail
export AWS_PAGER=""
export AWS_CLI_AUTO_PROMPT=off

error_log=$(mktemp)
trap 'rm -f -- "$error_log"' EXIT

while IFS= read -r component; do
  printf '対象: .github/workflows/cfnFIX/%s.yaml\n' "$component"
  plan=$(python3 .github/scripts/cloudformation-plan.py \
    --manifest depend.txt --plan-service "$component")
  stacks=$(jq -er '.stacks[] | [.name, .template] | @tsv' <<< "$plan")

  while IFS=$'\t' read -r stack template; do
    if ! status=$(aws cloudformation describe-stacks --stack-name "$stack" \
      --query 'Stacks[0].StackStatus' --output text 2>"$error_log"); then
      if grep -Fq 'ValidationError' "$error_log" \
        && grep -Fq "Stack with id $stack does not exist" "$error_log"; then
        status=NOT_FOUND
      else
        cat "$error_log" >&2
        exit 1
      fi
    fi

    case "$status" in
      NOT_FOUND|REVIEW_IN_PROGRESS) change_set_type=CREATE ;;
      ''|None)
        printf '%s: スタックの状態を取得できません。\n' "$stack" >&2
        exit 1
        ;;
      *) change_set_type=UPDATE ;;
    esac

    printf 'dry-run: %s %s (状態: %s, テンプレート: %s)\n' \
      "$change_set_type" "$stack" "$status" "$template"
    aws cloudformation validate-template --template-body "file://$template" >/dev/null
  done <<< "$stacks"
done <<< "$COMPONENTS"
