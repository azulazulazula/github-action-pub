#!/usr/bin/env bash
set -euo pipefail
export AWS_PAGER=""

state_dir="$RUNNER_TEMP/fixdepoy-ecs-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT"
cf() {
  aws cloudformation "$@"
}

if [[ ${1:-} == cleanup ]]; then
  for component in ECS NLB; do
    file="$state_dir/$component"
    [[ -s "$file" ]] || continue
    stack_id=$(<"$file")
    if [[ ! "$stack_id" =~ ^arn:aws:cloudformation:ap-south-1:798452926315:stack/eiei-mun-${component,,}-[0-9]{14}/[a-zA-Z0-9-]+$ ]]; then
      printf 'Unexpected stack ID for %s; stopping cleanup.\n' "$component" >&2
      exit 1
    fi
    printf 'Deleting stack: %s\n' "$stack_id"
    if ! cf delete-stack --stack-name "$stack_id" ||
       ! timeout 660 aws cloudformation wait stack-delete-complete --stack-name "$stack_id"; then
      cf describe-stack-events --stack-name "$stack_id" --no-paginate \
        --query "StackEvents[?ResourceStatus=='DELETE_FAILED'].[LogicalResourceId,ResourceStatusReason]" || true
      printf 'Cleanup incomplete: `%s`\n' "$stack_id" >> "$GITHUB_STEP_SUMMARY"
      exit 1
    fi
    printf 'Deleted: `%s`\n' "$stack_id" >> "$GITHUB_STEP_SUMMARY"
  done
  exit 0
fi

mkdir "$state_dir"
STACK_TIMESTAMP=$(date -u +%Y%m%d%H%M%S)

create_stack() {
  local component=$1 stack=$2 status change_set_name response change_set_id stack_id
  local capabilities=()
  if [[ "$component" == ECS ]]; then
    capabilities=(--capabilities CAPABILITY_NAMED_IAM)
  fi
  printf 'Stack: %s\n' "$stack"
  if status=$(cf describe-stacks --stack-name "$stack" --query 'Stacks[0].StackStatus' --output text 2>&1); then
    printf 'Stack already exists: %s (%s)\n' "$stack" "$status" >&2
    return 1
  fi
  if [[ "$status" != *"(ValidationError)"*"Stack with id $stack does not exist"* ]]; then
    printf '%s\n' "$status" >&2
    return 1
  fi
  change_set_name="cs-${STACK_TIMESTAMP:0:8}-$(openssl rand -hex 4)"
  response=$(cf create-change-set --stack-name "$stack" --change-set-type CREATE \
    --change-set-name "$change_set_name" "${capabilities[@]}" \
    --template-body "file://.github/workflows/cfnFIX/$component.yaml" \
    --query '[Id,StackId]' --output text)
  read -r change_set_id stack_id <<< "$response"
  printf '%s\n' "$stack_id" > "$state_dir/$component"
  printf 'Change set: %s\n' "$change_set_id"
  if ! timeout 300 aws cloudformation wait change-set-create-complete --change-set-name "$change_set_id"; then
    cf describe-change-set --change-set-name "$change_set_id" \
      --query '{Status:Status,Reason:StatusReason}' || true
    return 1
  fi
  cf execute-change-set --change-set-name "$change_set_id"
  if ! timeout 1500 aws cloudformation wait stack-create-complete --stack-name "$stack_id"; then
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
listener=$(stack_output "$nlb_stack" ProductionListenerArn)
dns=$(stack_output "$nlb_stack" DnsName)

service_status=$(
  aws ecs describe-services --cluster "$cluster" --services "$service" \
    --query 'services[0].[status,desiredCount,runningCount,pendingCount,deploymentConfiguration.strategy]' --output text
)
read -r state desired running pending strategy <<< "$service_status"
target_group=$(aws elbv2 describe-listeners --listener-arns "$listener" --output json |
  jq -er '
    .Listeners[0].DefaultActions[] | select(.Type == "forward") |
    if .ForwardConfig then
      [.ForwardConfig.TargetGroups[] | select((.Weight // 1) > 0) | .TargetGroupArn] |
      if length == 1 then .[0] else error("expected one active target group") end
    else .TargetGroupArn end')
healthy=$(aws elbv2 describe-target-health --target-group-arn "$target_group" \
  --query "length(TargetHealthDescriptions[?TargetHealth.State=='healthy'])" --output text)

{
  printf '## NLB / ECS 初回デプロイ\n\n'
  printf -- '- NLB: `%s` (CREATE_COMPLETE)\n- ECS: `%s` (CREATE_COMPLETE)\n' "$nlb_stack" "$ecs_stack"
  printf -- '- ECS: %s, %s/%s running, %s pending, strategy %s\n' "$state" "$running" "$desired" "$pending" "$strategy"
  printf -- '- NLB production target group: %s healthy, `%s`\n' "$healthy" "$dns"
} | tee -a "$GITHUB_STEP_SUMMARY"

[[ "$state" == ACTIVE && "$strategy" == BLUE_GREEN && "$pending" == 0 &&
   "$desired" =~ ^[1-9][0-9]*$ && "$running" == "$desired" && "$healthy" == "$desired" ]]
