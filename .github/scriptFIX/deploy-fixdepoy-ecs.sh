#!/usr/bin/env bash
set -euo pipefail
export AWS_PAGER=""

state_dir="$RUNNER_TEMP/fixdepoy-ecs-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT"
phase=${1:-standalone}
stack_prefix=eiei-mun
if [[ "$phase" == prepare || "$phase" == update ]]; then
  stack_prefix=eiei-mun-fc
fi
cf() {
  aws cloudformation "$@"
}

if [[ ${1:-} == cleanup ]]; then
  state_dir=${2:?stack ID directory required}
  stack_prefix=${3:?stack prefix required}
  [[ "$stack_prefix" == eiei-mun || "$stack_prefix" == eiei-mun-fc ]]
  for component in ECS NLB; do
    file="$state_dir/$component"
    [[ -s "$file" ]] || continue
    stack_id=$(<"$file")
    if [[ ! "$stack_id" =~ ^arn:aws:cloudformation:ap-south-1:798452926315:stack/$stack_prefix-${component,,}-[0-9]{14}/[a-zA-Z0-9-]+$ ]]; then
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
  local component=$1 stack=$2 template=$3 status change_set_name response change_set_id stack_id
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
    --template-body "file://$template" \
    --query '[Id,StackId]' --output text) || return 1
  read -r change_set_id stack_id <<< "$response"
  printf '%s\n' "$stack_id" > "$state_dir/$component"
  printf 'Change set: %s\n' "$change_set_id"
  if ! timeout 300 aws cloudformation wait change-set-create-complete --change-set-name "$change_set_id"; then
    cf describe-change-set --change-set-name "$change_set_id" \
      --query '{Status:Status,Reason:StatusReason}' || true
    return 1
  fi
  cf execute-change-set --change-set-name "$change_set_id" || return 1
  if ! timeout 1500 aws cloudformation wait stack-create-complete --stack-name "$stack_id"; then
    cf describe-stack-events --stack-name "$stack" --no-paginate \
      --query "StackEvents[?ResourceStatus=='CREATE_FAILED'].[Timestamp,LogicalResourceId,ResourceStatusReason]" || true
    return 1
  fi
}

stack_output() {
  cf describe-stacks --stack-name "$1" --query "Stacks[0].Outputs[?OutputKey=='$2'].OutputValue | [0]" --output text
}

log_ecs_deployment() {
  local stack=$1 deployment
  aws ecs describe-services --cluster "$stack" --services "$stack" \
    --query 'services[0].{LoadBalancers:loadBalancers,Events:events[:10].[createdAt,message]}' || true
  if deployment=$(aws ecs list-service-deployments --cluster "$stack" --service "$stack" \
    --query 'serviceDeployments[0].serviceDeploymentArn' --output text) &&
    [[ -n "$deployment" && "$deployment" != None ]]; then
    aws ecs describe-service-deployments --service-deployment-arns "$deployment" \
      --query 'serviceDeployments[0].{Arn:serviceDeploymentArn,Started:startedAt,Finished:finishedAt,Stage:lifecycleStage,Status:status,Reason:statusReason}' || true
  fi
}

nlb_stack="$stack_prefix-nlb-$STACK_TIMESTAMP"
ecs_stack="$stack_prefix-ecs-$STACK_TIMESTAMP"
ecs_template=.github/workflows/cfnFIX/ECS.yaml
if [[ ${TEST_LISTENER:-false} == true ]]; then
  if [[ $(grep -c '^[[:space:]]*ProductionListenerRule:' "$ecs_template") != 1 ]] ||
     grep -q '^[[:space:]]*TestListenerRule:' "$ecs_template"; then
    printf 'Unexpected ECS listener configuration; stopping comparison.\n' >&2
    exit 1
  fi
  sed '/^[[:space:]]*ProductionListenerRule:/a\            TestListenerRule: !ImportValue fixdepoy-nlb-test-listener-arn' \
    "$ecs_template" > "$state_dir/ECS-with-test-listener.yaml"
  ecs_template="$state_dir/ECS-with-test-listener.yaml"
fi
image_pattern='^798452926315\.dkr\.ecr\.ap-south-1\.amazonaws\.com/eiei-mun-ecr@sha256:[a-f0-9]{64}$'
render_ecs_template() {
  local image=$1 destination=$2
  [[ "$image" =~ $image_pattern ]]
  [[ $(grep -c '^[[:space:]]*Image:' "$ecs_template") == 1 ]]
  [[ $(grep -c '^[[:space:]]*ContainerDefinitions:' "$ecs_template") == 1 ]]
  sed -e "s|^          Image:.*|          Image: $image|" \
    -e '/^      ContainerDefinitions:/i\      ExecutionRoleArn: arn:aws:iam::798452926315:role/ecsTaskExecutionRole' \
    "$ecs_template" > "$destination"
  grep -Fq "Image: $image" "$destination"
  grep -q '^      ExecutionRoleArn:' "$destination"
}

if [[ "$phase" == update ]]; then
  [[ "${PREPARED_STACK_SUFFIX:-}" =~ ^[0-9]{14}$ ]]
  ecs_stack="$stack_prefix-ecs-$PREPARED_STACK_SUFFIX"
  nlb_stack="$stack_prefix-nlb-$PREPARED_STACK_SUFFIX"
  ecs_status=$(cf describe-stacks --stack-name "$ecs_stack" --query 'Stacks[0].StackStatus' --output text)
  nlb_status=$(cf describe-stacks --stack-name "$nlb_stack" --query 'Stacks[0].StackStatus' --output text)
  [[ "$ecs_status" =~ ^(CREATE_COMPLETE|UPDATE_COMPLETE|UPDATE_ROLLBACK_COMPLETE)$ && "$nlb_status" == CREATE_COMPLETE ]]
else
  if [[ "$phase" == prepare ]]; then
    render_ecs_template "$FIXCONTENA_BLUE_IMAGE" "$state_dir/ECS-blue.yaml"
    ecs_template="$state_dir/ECS-blue.yaml"
  fi
  printf 'ECS TestListenerRule enabled: %s\n' "${TEST_LISTENER:-false}" | tee -a "$GITHUB_STEP_SUMMARY"
  create_stack NLB "$nlb_stack" .github/workflows/cfnFIX/NLB.yaml
  ecs_result=0
  create_stack ECS "$ecs_stack" "$ecs_template" || ecs_result=$?
  log_ecs_deployment "$ecs_stack"
  if (( ecs_result != 0 )); then
    exit "$ecs_result"
  fi
fi

listener=$(stack_output "$nlb_stack" ProductionListenerArn)
cluster=$(stack_output "$ecs_stack" ClusterName)
service=$(stack_output "$ecs_stack" ServiceName)
dns=$(stack_output "$nlb_stack" DnsName)

verify_service() {
  local service_status state desired running pending strategy healthy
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
    printf '\n## NLB / ECS %s\n\n' "$1"
    printf -- '- NLB: `%s`\n- ECS: `%s`\n' "$nlb_stack" "$ecs_stack"
    printf -- '- ECS: %s, %s/%s running, %s pending, strategy %s\n' "$state" "$running" "$desired" "$pending" "$strategy"
    printf -- '- NLB production target group: %s healthy, `%s`\n' "$healthy" "$dns"
  } | tee -a "$GITHUB_STEP_SUMMARY"

  [[ "$state" == ACTIVE && "$strategy" == BLUE_GREEN && "$pending" == 0 &&
   "$desired" =~ ^[1-9][0-9]*$ && "$running" == "$desired" && "$healthy" == "$desired" ]]
}

if [[ "$phase" != update ]]; then
  verify_service '初回デプロイ'
  if [[ "$phase" == prepare ]]; then
    printf '\n再利用するスタック識別子: `%s`\n' "$STACK_TIMESTAMP" >> "$GITHUB_STEP_SUMMARY"
  fi
  exit 0
fi

verify_service '更新前'
current_task=$(aws ecs describe-services --cluster "$cluster" --services "$service" \
  --query 'services[0].taskDefinition' --output text)
current_image=$(aws ecs describe-task-definition --task-definition "$current_task" \
  --query "taskDefinition.containerDefinitions[?name=='web'].image | [0]" --output text)
[[ "$current_image" =~ $image_pattern && "$FIXCONTENA_GREEN_IMAGE" =~ $image_pattern ]]
if [[ "$current_image" == "$FIXCONTENA_GREEN_IMAGE" ]]; then
  printf 'unchanged=true\n' >> "$GITHUB_OUTPUT"
  exit 0
fi
render_ecs_template "$FIXCONTENA_GREEN_IMAGE" "$state_dir/ECS-green.yaml"

blue_target_group=$target_group
blue_deployment=$(aws ecs list-service-deployments --cluster "$cluster" --service "$service" \
  --query 'serviceDeployments[0].serviceDeploymentArn' --output text)
[[ "$blue_deployment" == arn:* ]]
change_set=$(cf create-change-set --stack-name "$ecs_stack" --change-set-type UPDATE \
  --change-set-name "cs-${STACK_TIMESTAMP:0:8}-$(openssl rand -hex 4)" --capabilities CAPABILITY_NAMED_IAM \
  --template-body "file://$state_dir/ECS-green.yaml" --query Id --output text)
if ! timeout 300 aws cloudformation wait change-set-create-complete --change-set-name "$change_set"; then
  cf describe-change-set --change-set-name "$change_set" --query '{Status:Status,Reason:StatusReason}' || true
  exit 1
fi
# Application releases can update only the task definition and its ECS service.
changes=$(cf describe-change-set --change-set-name "$change_set" --query 'Changes[].ResourceChange' --output json)
if ! jq -e 'length > 0 and all(.[]; .Action == "Modify" and
    (.LogicalResourceId == "TaskDefinition" or
     (.LogicalResourceId == "Service" and .Replacement == "False")))' <<< "$changes" >/dev/null; then
  printf '%s\n' "$changes" >&2
  exit 1
fi
cf execute-change-set --change-set-name "$change_set"
if ! timeout 1500 aws cloudformation wait stack-update-complete --stack-name "$ecs_stack"; then
  log_ecs_deployment "$ecs_stack"
  status=$(cf describe-stacks --stack-name "$ecs_stack" --query 'Stacks[0].StackStatus' --output text) || status=UNKNOWN
  printf 'rollback=%s\n' "$status" >> "$GITHUB_OUTPUT"
  cf describe-stack-events --stack-name "$ecs_stack" --no-paginate \
    --query "StackEvents[?ResourceStatus=='UPDATE_FAILED'].[Timestamp,LogicalResourceId,ResourceStatusReason]" || true
  exit 1
fi
green_deployment=$(aws ecs list-service-deployments --cluster "$cluster" --service "$service" \
  --query 'serviceDeployments[0].serviceDeploymentArn' --output text)
[[ "$green_deployment" == arn:* && "$green_deployment" != "$blue_deployment" ]]
deployment_status=$(aws ecs describe-service-deployments --service-deployment-arns "$green_deployment" \
  --query 'serviceDeployments[0].status' --output text)
printf 'Green deployment: %s (%s)\n' "$green_deployment" "$deployment_status" | tee -a "$GITHUB_STEP_SUMMARY"
[[ "$deployment_status" == SUCCESSFUL ]]
verify_service 'Green 切り替え後'
[[ "$target_group" != "$blue_target_group" ]]
task_list=$(aws ecs list-tasks --cluster "$cluster" --service-name "$service" \
  --desired-status RUNNING --query taskArns --output text)
read -r -a tasks <<< "$task_list"
[[ "${#tasks[@]}" -eq 1 && "${tasks[0]}" == arn:* ]]
task_details=$(aws ecs describe-tasks --cluster "$cluster" --tasks "${tasks[@]}" \
  --query "tasks[0].[taskDefinitionArn, (containers[?name=='web'].imageDigest | [0])]" --output text)
read -r task_definition_arn running_digest <<< "$task_details"
[[ "$task_definition_arn" == arn:* ]]
[[ "$running_digest" == "${FIXCONTENA_GREEN_IMAGE##*@}" ]]
printf 'Green image digest: %s\n' "$running_digest" | tee -a "$GITHUB_STEP_SUMMARY"
aws ecs describe-task-definition --task-definition "$task_definition_arn" \
  --query taskDefinition --output json |
  jq -e '.containerDefinitions |= map(del(.environment, .environmentFiles, .secrets, .repositoryCredentials, .logConfiguration.secretOptions))' \
  > "$RUNNER_TEMP/fixcontena-task-definition.json"
printf 'unchanged=false\n' >> "$GITHUB_OUTPUT"
