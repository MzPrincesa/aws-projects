# EduTech Corp. - CloudFormation Environments

One parameterized template (`edutech-environment.yaml`) builds a complete,
isolated environment. `deploy.sh` supplies the per-environment values.

| Env     | VPC CIDR     | Subnets                     | Instance  | Stack name       |
|---------|--------------|-----------------------------|-----------|------------------|
| dev     | 10.10.0.0/16 | 10.10.1.0/24, 10.10.2.0/24  | t3.micro  | edutech-dev      |
| staging | 10.20.0.0/16 | 10.20.1.0/24, 10.20.2.0/24  | t3.small  | edutech-staging  |
| prod    | 10.30.0.0/16 | 10.30.1.0/24, 10.30.2.0/24  | t3.medium | edutech-prod     |

## Prerequisites
- AWS CLI v2 configured (`aws configure`), with permissions for CloudFormation, EC2, VPC, IAM, SSM
- Region: defaults to us-east-1; override with `export AWS_REGION=eu-west-1`

## Deploy
    ./deploy.sh dev
    ./deploy.sh staging
    ./deploy.sh prod

## Verify
1. Open the `WebsiteUrl` output in a browser - you should see the environment name.
2. Confirm isolation: `aws ec2 describe-vpcs --filters Name=tag:Project,Values=EduTech`
   shows three VPCs with different CIDRs and no peering connections between them.
3. Shell access (no SSH needed): `aws ssm start-session --target <WebServerInstanceId>`

## Change an environment
1. Edit `edutech-environment.yaml` (or the values in `deploy.sh`).
2. Test in dev first: `./deploy.sh dev`
3. To preview changes without applying, add `--no-execute-changeset` to the
   `aws cloudformation deploy` command and inspect the change set in the console.
4. Promote: staging, then prod.
Never edit resources by hand in the console - that causes drift. Check with:
`aws cloudformation detect-stack-drift --stack-name edutech-dev`

## Tear down
    aws cloudformation delete-stack --stack-name edutech-dev
    aws cloudformation wait stack-delete-complete --stack-name edutech-dev

## Troubleshooting
- Stack ends in ROLLBACK_COMPLETE: it must be deleted before redeploying. Read the
  failure reason under the stack's Events tab.
- "Requires capabilities: [CAPABILITY_IAM]": the template creates an IAM role; the flag is already in deploy.sh.
- Page does not load right after deploy: wait 1-2 minutes for UserData to finish installing Apache.


aws cloudformation create-stack --stack-name edutech-dev --template-body file://templates/packaged-root.yaml --parameters file://parameters/dev.json --capabilities CAPABILITY_IAM

Network stack creation failed cz it requires CAPABILITY_AUTO_EXPAND. 
Had to run 
aws cloudformation create-stack --stack-name edutech-dev --template-body file://templates/packaged-root.yaml --parameters file://parameters/dev.json --capabilities CAPABILITY_AUTO_EXPAND

Compute stack failed cz it requires CAPABILITY_IAM
Had to run 
aws cloudformation create-stack --stack-name edutech-dev --template-body file://templates/packaged-root.yaml --parameters file://parameters/dev.json --capabilities CAPABILITY_AUTO_EXPAND CAPABILITY_IAM

aws cloudformation describe-stacks \
  --stack-name edutech-dev \
  --query 'Stacks[0].Outputs' \
  --output table

on to staging & prod
for ENV in staging prod; do
  aws cloudformation create-stack \
    --stack-name "edutech-${ENV}" \
    --template-body file://templates/packaged-root.yaml \
    --parameters "file://parameters/${ENV}.json" \
    --capabilities CAPABILITY_AUTO_EXPAND CAPABILITY_IAM \
    --region us-east-1
done

aws cloudformation describe-stacks \
  --stack-name edutech-staging edutech-prod \
  --query 'Stacks[*].[StackName,StackStatus]' \
  --output table \
  --region us-east-1

for ENV in dev staging prod; do
  echo "===== ${ENV^^} ====="
  aws cloudformation describe-stacks \
    --stack-name "edutech-${ENV}" \
    --query 'Stacks[0].Outputs[*].[OutputKey,OutputValue]' \
    --output table \
    --region us-east-1
done

