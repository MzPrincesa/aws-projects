#!/usr/bin/env bash
# Usage: ./scripts/deploy.sh <dev|staging|prod>   (run from the repo root)
# Packages the nested templates to S3, then deploys the parent stack.
set -euo pipefail

ENV="${1:-}"
REGION="${AWS_REGION:-us-east-1}"
ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
BUCKET="edutech-cfn-artifacts"   # S3 names are globally unique

case "$ENV" in
  dev)     VPC=10.10.0.0/16; SUB1=10.10.1.0/24; SUB2=10.10.2.0/24; TYPE=t3.micro  ;;
  staging) VPC=10.20.0.0/16; SUB1=10.20.1.0/24; SUB2=10.20.2.0/24; TYPE=t3.micro  ;;
  prod)    VPC=10.30.0.0/16; SUB1=10.30.1.0/24; SUB2=10.30.2.0/24; TYPE=t3.micro  ;;
  *) echo "Usage: $0 <dev|staging|prod>"; exit 1 ;;
esac

mkdir -p build

echo ">> Packaging templates to s3://${BUCKET} ..."
aws cloudformation package \
  --template-file templates/root.yaml \
  --s3-bucket "$BUCKET" \
  --output-template-file build/packaged.yaml \
  --region "$REGION"

echo ">> Deploying edutech-${ENV} to ${REGION} ..."
aws cloudformation deploy \
  --stack-name "edutech-${ENV}" \
  --template-file build/packaged.yaml \
  --parameter-overrides \
      EnvironmentName="$ENV" VpcCidr="$VPC" \
      PublicSubnet1Cidr="$SUB1" PublicSubnet2Cidr="$SUB2" \
      InstanceType="$TYPE" \
  --capabilities CAPABILITY_IAM \
  --tags Project=EduTech Environment="$ENV" \
  --region "$REGION"

echo ">> Outputs:"
aws cloudformation describe-stacks --stack-name "edutech-${ENV}" \
  --region "$REGION" --query "Stacks[0].Outputs" --output table