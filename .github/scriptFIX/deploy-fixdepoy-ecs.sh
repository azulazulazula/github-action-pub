#!/usr/bin/env bash
set -euo pipefail
export AWS_PAGER=""

if [[ ! "$STACK_TIMESTAMP" =~ ^[0-9]{14}$ ]]; then
  printf 'stack_timestamp must be YYYYMMDDhhmmss (UTC).\n' >&2
  exit 1
fi

cf() {
  aws cloudformation "$@"
}

create_stack() {
  local component=$1 stack=$2 status change_set_name change_set_id
  local capabilities=()
  if [[ "$component" == ECS ]]; then
    capabilities=(--capabilities CAPABILITY_NAMED_IAM)
  fi
  printf 'Stack: %s\n' "$stack"
  if ! status=$(cf describe-stacks --stack-name "$stack" --query 'Stacks[0].StackStatus' --output text 2>&1); then
    if [[ "$status" != *"(ValidationError)"*"Stack with id $stack does not exist"* ]]; then
      printf '%s\n' "$status" >&2
      return 1
    fi
    status=ABSENT
  fi
  case $status in
    CREATE_COMPLETE) return 0 ;;
    ABSENT|REVIEW_IN_PROGRESS)
      change_set_name="cs-$(date -u +%Y%m%d)-$(openssl rand -hex 4)"
      change_set_id=$(cf create-change-set --stack-name "$stack" --change-set-type CREATE \
        --change-set-name "$change_set_name" "${capabilities[@]}" \
        --template-body "file://.github/workflows/cfnFIX/$component.yaml" \
        --query Id --output text)
      printf 'Change set: %s\n' "$change_set_id"
      if ! timeout 300 aws cloudformation wait change-set-create-complete --change-set-name "$change_set_id"; then
        cf describe-change-set --change-set-name "$change_set_id" \
          --query '{Status:Status,Reason:StatusReason}' || true
        return 1
      fi
      cf execute-change-set --change-set-name "$change_set_id"
      ;;
    CREATE_IN_PROGRESS) ;;
    *)
      printf '%s is in %s. Check its stack events before retrying.\n' "$stack" "$status" >&2
      return 1
      ;;
  esac
  if ! timeout 720 aws cloudformation wait stack-create-complete --stack-name "$stack"; then
    cf describe-stack-events --stack-name "$stack" --no-paginate \
      --query "StackEvents[?ResourceStatus=='CREATE_FAILED'].[LogicalResourceId,ResourceStatusReason]" || true
    return 1
  fi
}

stack_output() {
  cf describe-stacks --stack-name "$1" --query "Stacks[0].Outputs[?OutputKey=='$2'].OutputValue | [0]" --output text
}

nlb_stack="eiei-mun-nlb-$STACK_TIMESTAMP"
ecs_stack="eiei-mun-ecs-$STACK_TIMESTAMP"
create_stack NLB "$nlb_stack"
create_stack ECS "$ecs_stack"

cluster=$(stack_output "$ecs_stack" ClusterName)
service=$(stack_output "$ecs_stack" ServiceName)
blue_group=$(stack_output "$nlb_stack" BlueTargetGroupArn)
dns=$(stack_output "$nlb_stack" DnsName)

service_status=$(
  aws ecs describe-services --cluster "$cluster" --services "$service" \
    --query 'services[0].[status,desiredCount,runningCount,pendingCount,deploymentConfiguration.strategy]' --output text
)
read -r state desired running pending strategy <<< "$service_status"
healthy=$(aws elbv2 describe-target-health --target-group-arn "$blue_group" \
  --query "length(TargetHealthDescriptions[?TargetHealth.State=='healthy'])" --output text)

{
  printf '## NLB / ECS 初回デプロイ\n\n'
  printf -- '- NLB: `%s` (CREATE_COMPLETE)\n- ECS: `%s` (CREATE_COMPLETE)\n' "$nlb_stack" "$ecs_stack"
  printf -- '- ECS: %s, %s/%s running, %s pending, strategy %s\n' "$state" "$running" "$desired" "$pending" "$strategy"
  printf -- '- NLB Blue: %s healthy, `%s`\n' "$healthy" "$dns"
} | tee -a "$GITHUB_STEP_SUMMARY"

[[ "$state" == ACTIVE && "$strategy" == BLUE_GREEN && "$pending" == 0 &&
   "$desired" =~ ^[1-9][0-9]*$ && "$running" == "$desired" && "$healthy" == "$desired" ]]
