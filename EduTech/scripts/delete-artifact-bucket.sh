#!/usr/bin/env bash
# Usage: ./scripts/delete-artifact-bucket.sh
# Run from the repository root.
# PERMANENTLY deletes the versioned S3 artifact bucket, including every object
# version and delete marker. Delete the environment stacks first.
# After this, scripts/deploy.sh will not work until you re-run
# scripts/artifact-bucket.sh to recreate the bucket.

set -euo pipefail

# ${VAR:-default} also applies the default when AWS_REGION is set but empty.
REGION="${AWS_REGION:-us-east-1}"
ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"

if [ -z "$REGION" ] || [ -z "$ACCOUNT_ID" ]; then
  echo "Could not determine region or account ID. Check your AWS CLI configuration."
  exit 1
fi

BUCKET="edutech-cfn-artifacts-${ACCOUNT_ID}-${REGION}"

echo ">> Region: ${REGION}"
echo ">> Bucket: ${BUCKET}"

# Stop early if the bucket does not exist (or you cannot access it)
if ! aws s3api head-bucket --bucket "$BUCKET" --region "$REGION" 2>/dev/null; then
  echo "Bucket not found or not accessible. Nothing to delete."
  exit 1
fi

echo
echo "This will PERMANENTLY delete the bucket and every version of every object in it."
read -r -p "Type the bucket name to confirm: " ANSWER
if [ "$ANSWER" != "$BUCKET" ]; then
  echo "Name did not match. Aborting; nothing was deleted."
  exit 1
fi

# S3 tracks object versions and delete markers separately; remove both.
for TYPE in Versions DeleteMarkers; do
  echo ">> Removing ${TYPE}..."
  aws s3api list-object-versions \
    --bucket "$BUCKET" --region "$REGION" \
    --query "${TYPE}[].[Key,VersionId]" --output text |
  while read -r KEY VERSION; do
    # The CLI prints "None" when the list is empty
    if [ -n "$KEY" ] && [ "$KEY" != "None" ]; then
      aws s3api delete-object \
        --bucket "$BUCKET" --key "$KEY" \
        --version-id "$VERSION" --region "$REGION" > /dev/null
    fi
  done
done

echo ">> Deleting the empty bucket..."
aws s3api delete-bucket --bucket "$BUCKET" --region "$REGION"

echo ">> Done. Bucket ${BUCKET} has been deleted."