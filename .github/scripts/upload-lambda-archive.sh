#!/usr/bin/env bash
set -euo pipefail
zip_basename="test"
s3_stack=eiei-mun-s3-prototype
if [[ ! -f depend2.txt ]]; then
  s3_plan=$(python3 .github/scripts/cloudformation-plan.py --manifest depend.txt --plan-service S3)
  s3_stack=$(jq -er '.stacks[0].name' <<<"$s3_plan")
fi
bucket=$(aws cloudformation describe-stacks --stack-name "$s3_stack" \
  --query "Stacks[0].Outputs[?OutputKey=='BucketName'].OutputValue | [0]" --output text)
[[ -n "$bucket" && "$bucket" != None ]] || { echo "S3 スタックのバケットが見つかりません。" >&2; exit 1; }
archive="$RUNNER_TEMP/${zip_basename}.zip"
key="lambda/hello-world/${zip_basename}.zip"
python3 -m zipfile -c "$archive" src/lambda/index.py
version=$(aws s3api put-object --bucket "$bucket" --key "$key" --body "$archive" \
  --content-type application/zip --query VersionId --output text)
case "$version" in
  ''|None|null) echo "Lambda ZIP の S3 VersionId が取得できません。" >&2; exit 1 ;;
esac
printf 'LAMBDA_CODE_%s=%s\n' BUCKET "$bucket" KEY "$key" VERSION "$version" >> "$GITHUB_ENV"
