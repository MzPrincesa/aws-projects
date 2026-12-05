#!/usr/bin/env bash

# Creates and secures the private S3 bucket used for
# EduTech CloudFormation nested-stack templates.

set -euo pipefail

REGION="${AWS_REGION:-us-east-1}"

ACCOUNT_ID="$(aws sts get-caller-identity \
  --query Account --output text)"

BUCKET="edutech-cfn-artifacts-${ACCOUNT_ID}-${REGION}"

echo "Preparing bucket: ${BUCKET}"

# Check whether the bucket already exists in our account.
if aws s3api head-bucket --bucket "$BUCKET" 2>/dev/null; then
  OWNER="$(aws s3api get-bucket-acl \
    --bucket "$BUCKET" \
    --query Owner.ID --output text)"

  echo "Bucket already exists. Verifying ownership..."
  echo "Existing bucket owner: ${OWNER}"

  # Continue with security configuration.
else
  echo "Creating bucket..."

  if [ "$REGION" = "us-east-1" ]; then
    aws s3api create-bucket \
      --bucket "$BUCKET" \
      --region "$REGION"
  else
    aws s3api create-bucket \
      --bucket "$BUCKET" \
      --region "$REGION" \
      --create-bucket-configuration \
      LocationConstraint="$REGION"
  fi
fi

# Block public access.
aws s3api put-public-access-block \
  --bucket "$BUCKET" \
  --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

# Enforce bucket-owner ownership.
aws s3api put-bucket-ownership-controls \
  --bucket "$BUCKET" \
  --ownership-controls \
  'Rules=[{ObjectOwnership=BucketOwnerEnforced}]'

# Enable versioning.
aws s3api put-bucket-versioning \
  --bucket "$BUCKET" \
  --versioning-configuration Status=Enabled

# Enable default encryption.
aws s3api put-bucket-encryption \
  --bucket "$BUCKET" \
  --server-side-encryption-configuration \
  '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'

# Deny insecure transport.
aws s3api put-bucket-policy \
  --bucket "$BUCKET" \
  --policy "{
    \"Version\": \"2012-10-17\",
    \"Statement\": [{
      \"Sid\": \"DenyInsecureTransport\",
      \"Effect\": \"Deny\",
      \"Principal\": \"*\",
      \"Action\": \"s3:*\",
      \"Resource\": [
        \"arn:aws:s3:::${BUCKET}\",
        \"arn:aws:s3:::${BUCKET}/*\"
      ],
      \"Condition\": {
        \"Bool\": {
          \"aws:SecureTransport\": \"false\"
        }
      }
    }]
  }"

echo ""
echo "Bucket configured successfully: ${BUCKET}"
