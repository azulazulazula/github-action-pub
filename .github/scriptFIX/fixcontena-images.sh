#!/usr/bin/env bash
set -euo pipefail
export AWS_PAGER=""

registry="$AWS_ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com"
uri="$registry/$ECR_REPOSITORY"
suffix="$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT"

image_digest() {
  aws ecr describe-images --repository-name "$ECR_REPOSITORY" \
    --image-ids "imageTag=$1" --query 'imageDetails[0].imageDigest' --output text
}

if [[ ${1:-} == promote ]]; then
  manifest=$(aws ecr batch-get-image --repository-name "$ECR_REPOSITORY" \
    --image-ids "imageDigest=${FIXCONTENA_GREEN_IMAGE##*@}" --query 'images[0].imageManifest' --output text)
  [[ "$manifest" != None && -n "$manifest" ]]
  aws ecr put-image --repository-name "$ECR_REPOSITORY" --image-tag "release-$suffix" \
    --image-manifest "$manifest" --query 'image.imageId.imageTag' --output text
  exit 0
fi

aws ecr describe-repositories --repository-names "$ECR_REPOSITORY" \
  --query 'repositories[0].repositoryUri' --output text
aws ecr get-login-password | docker login --username AWS --password-stdin "$registry"

build_image() {
  # Use one platform manifest so the ECR digest is also the ECS task digest.
  docker build --platform linux/amd64 --provenance=false --sbom=false \
    --build-arg "APP_VERSION=$2" -t "$uri:$1" docker/fixcontena
}

if [[ ${1:-} == prepare ]]; then
  blue=$(aws ecr describe-images --repository-name "$ECR_REPOSITORY" --output json |
    jq -r '[.imageDetails[] as $image | $image.imageTags[]? |
      capture("^release-(?<run>[0-9]+)-(?<attempt>[0-9]+)$") |
      {run:(.run|tonumber),attempt:(.attempt|tonumber),digest:$image.imageDigest}] |
      sort_by(.run,.attempt) | last | .digest // empty')
  if [[ -z "$blue" ]]; then
    build_image "bootstrap-$suffix" bootstrap
    docker push "$uri:bootstrap-$suffix"
    blue=$(image_digest "bootstrap-$suffix")
  fi
  [[ "$blue" =~ ^sha256:[a-f0-9]{64}$ ]]
  printf 'blue=%s@%s\n' "$uri" "$blue" >> "$GITHUB_OUTPUT"
  exit 0
fi

tag="candidate-$GITHUB_SHA-$suffix"
build_image "$tag" "$GITHUB_SHA"
container=$(docker run -d -p 127.0.0.1::80/tcp "$uri:$tag")
trap 'docker rm -f "$container" >/dev/null' EXIT
address=$(docker port "$container" 80/tcp)
[[ "$(curl --fail --silent --show-error --retry 8 --retry-connrefused --max-time 5 "http://$address/healthz")" == ok ]]
[[ "$(curl --fail --silent --show-error --max-time 5 "http://$address/")" == "Fixcontena $GITHUB_SHA" ]]
docker push "$uri:$tag"
green=$(image_digest "$tag")
[[ "$green" =~ ^sha256:[a-f0-9]{64}$ ]]
printf 'green=%s@%s\n' "$uri" "$green" >> "$GITHUB_OUTPUT"
