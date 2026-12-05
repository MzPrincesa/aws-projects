#!/usr/bin/env bash
# Usage: ./scripts/deploy.sh <dev|staging|prod>
# Run from the repository root.
# Packages nested templates to S3, creates the environment stack,
# waits for completion, and displays stack outputs.
# Note: this script only CREATES stacks. To change an existing one, see the
# update procedure in the README.

set -euo pipefail

ENV="${1:-}"
REGION="${AWS_REGION:-us-east-1}"

# Validate environment argument
case "$ENV" in
  dev|staging|prod)
    ;;
  *)
    echo "Usage: $0 <dev|staging|prod>"
    exit 1
    ;;
esac

# Identify AWS account and artifact bucket
ACCOUNT_ID="$(aws sts get-caller-identity \
  --query Account \
  --output text)"

BUCKET="edutech-cfn-artifacts-${ACCOUNT_ID}-${REGION}"

echo ">> Environment: ${ENV}"
echo ">> Region: ${REGION}"
echo ">> Artifact bucket: ${BUCKET}"

# build/ is git-ignored, so it does not exist in a fresh clone.
mkdir -p build

# Package nested CloudFormation templates
echo ">> Packaging CloudFormation templates..."

aws cloudformation package \
  --template-file templates/root.yaml \
  --s3-bucket "$BUCKET" \
  --output-template-file build/packaged-root.yaml \
  --region "$REGION"

# Create the environment stack
echo ">> Creating edutech-${ENV}..."

aws cloudformation create-stack \
  --stack-name "edutech-${ENV}" \
  --template-body file://build/packaged-root.yaml \
  --parameters "file://parameters/${ENV}.json" \
  --capabilities CAPABILITY_IAM \
  --region "$REGION"

# Wait for stack creation to complete
echo ">> Waiting for stack creation to complete..."

aws cloudformation wait stack-create-complete \
  --stack-name "edutech-${ENV}" \
  --region "$REGION"

# Display stack outputs
echo ">> Stack created successfully. Retrieving outputs..."

aws cloudformation describe-stacks \
  --stack-name "edutech-${ENV}" \
  --query "Stacks[0].Outputs" \
  --output table \
  --region "$REGION"

echo ">> Deployment completed successfully."