# inner-circle: A Containerized App on AWS ECS Fargate

A hands-on walkthrough of taking a small Node.js app from a Docker image to a hardened, Terraform-managed, CI/CD-deployed AWS environment. Everything is first built step by step with the AWS CLI, then hardened, then converted to infrastructure as code.

> **Note:** The AWS resources from this project have since been torn down (see [Teardown](#20-teardown)). Commands use placeholders such as `YOUR_VPC_ID` and `YOUR_ACCOUNT_ID`. Replace them with your own values.

## Contents

1. [Prerequisites](#prerequisites)
2. [Docker setup, login and build](#1-docker-setup-login-and-build)
3. [Create the ECR repository and authenticate Docker](#2-create-the-ecr-repository-and-authenticate-docker)
4. [Tag and push the image](#3-tag-and-push-the-image)
5. [Create the ECS cluster](#4-create-the-ecs-cluster)
6. [Create the ECS task execution role](#5-create-the-ecs-task-execution-role)
7. [Create the Fargate task definition](#6-create-the-fargate-task-definition)
8. [Create a security group with temporary direct access](#7-create-a-security-group-with-temporary-direct-access)
9. [Launch the Fargate task and test it](#8-launch-the-fargate-task-and-test-it)
10. [Create the ALB](#9-create-the-alb)
11. [Create the ECS service](#10-create-the-ecs-service)
12. [Add DynamoDB](#11-add-dynamodb)
13. [Move Fargate into the private subnets](#12-move-fargate-into-the-private-subnets)
14. [ECR image scanning](#13-ecr-image-scanning)
15. [Tighten the DynamoDB policy](#14-tighten-the-dynamodb-policy)
16. [Secrets Manager](#15-secrets-manager)
17. [ALB hardening](#16-alb-hardening)
18. [ECS autoscaling](#17-ecs-autoscaling)
19. [Terraform](#18-terraform)
20. [GitHub Actions](#19-github-actions)
21. [Teardown](#20-teardown)

---

## Prerequisites

- A Docker account
- Basic knowledge of Docker: use cases and commands
- An AWS account
- Basic knowledge of AWS: console, IAM, users, ECS, ECR
- A simple web app to use for this project

---

## 1. Docker setup, login and build

Install Docker from the official site: <https://www.docker.com/get-started/>

To check that the installation worked, run:

```bash
docker --version
```

It should print the installed version and build.

> **Note:** If you are using GitHub Codespaces (as I did), Docker is already installed. Just run the version command.

Create an account at [hub.docker.com/signup](https://hub.docker.com/signup). To connect your system to your Docker account, run:

```bash
docker login
```

### About the app

The app was cloned from [joshi-kaushal/members-only](https://github.com/joshi-kaushal/members-only). I stripped it down because I wasn't interested in going through the motions of updating all the dependencies and app code. Ain't looking to be a Node.js developer... hehehehe.

If you want to recreate an updated version, check your Node and nvm versions, then edit your Dockerfile and `package.json` accordingly.

### What the dependencies do

For newbies like me, here is what the dependencies do:

| Dependency | Where / why |
|---|---|
| `async` | Controller async flow |
| `bcryptjs` | Password hashing |
| `compression` | Response compression |
| `connect-flash` | Flash messages |
| `cookie-parser` | Cookie parsing |
| `debug` | Server debugging |
| `dotenv` | Environment variables |
| `express` | Web framework |
| `express-session` | User sessions |
| `express-validator` | Input validation |
| `hbs` | Express view engine |
| `helmet` | Security headers |
| `http-errors` | HTTP errors |
| `moment` | Date/time handling |
| `mongoose` | MongoDB |
| `morgan` | HTTP request logging |
| `passport` | Authentication |
| `passport-local` | Local username/password strategy |
| `dateformat` | Date formatting |

### Build and run

Build your image:

```bash
docker build -t YOUR_IMAGE_NAME .
```

Run your container:

```bash
docker run YOUR_IMAGE_NAME
```

---

## 2. Create the ECR repository and authenticate Docker

```bash
aws ecr create-repository \
    --repository-name project-a/sample-repo
```

```bash
aws ecr get-login-password --region YOUR_REGION | docker login --username AWS --password-stdin YOUR_ACCOUNT_ID.dkr.ecr.YOUR_REGION.amazonaws.com
```

---

## 3. Tag and push the image

```bash
docker tag YOUR_IMAGE_NAME YOUR_ACCOUNT_ID.dkr.ecr.YOUR_REGION.amazonaws.com/YOUR_REPO_NAME:YOUR_TAG
docker push YOUR_ACCOUNT_ID.dkr.ecr.YOUR_REGION.amazonaws.com/YOUR_REPO_NAME:YOUR_TAG
```

---

## 4. Create the ECS cluster

```bash
aws ecs create-cluster \
    --cluster-name inner-circle-cluster
```

---

## 5. Create the ECS task execution role

Create a JSON file containing the trust policy to use for the IAM role (`ecs-task-trust-policy.json`).

Create an IAM role named `ecsTaskExecutionRole` using the trust policy from the previous step:

```bash
aws iam create-role \
      --role-name ecsTaskExecutionRole \
      --assume-role-policy-document file://ecs-task-trust-policy.json
```

Attach the AWS managed policy:

```bash
aws iam attach-role-policy \
      --role-name ecsTaskExecutionRole \
      --policy-arn arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy
```

---

## 6. Create the Fargate task definition

Create the CloudWatch log group:

```bash
aws logs create-log-group \
  --log-group-name YOUR_LOG_GROUP_NAME
```

Create your task definition JSON file (`fargate-task.json`), then register it:

```bash
aws ecs register-task-definition --cli-input-json file://fargate-task.json
```

---

## 7. Create a security group with temporary direct access

Create the security group:

```bash
aws ec2 create-security-group \
  --group-name YOUR_SECURITY_GROUP_NAME \
  --description "YOUR_DESCRIPTION" \
  --vpc-id YOUR_VPC_ID \
  --region YOUR_REGION
```

Allow temporary direct HTTP access to the app port:

```bash
aws ec2 authorize-security-group-ingress \
  --group-id YOUR_SECURITY_GROUP_ID \
  --protocol tcp \
  --port 3000 \
  --cidr 0.0.0.0/0
```

> **Note:** This open rule is temporary. It is removed in [step 10](#10-create-the-ecs-service) once the ALB is working.

---

## 8. Launch the Fargate task and test it

Launch the task in a public subnet:

```bash
aws ecs run-task \
  --cluster YOUR_CLUSTER_NAME \
  --task-definition YOUR_TASK_DEFINITION \
  --launch-type FARGATE \
  --network-configuration "awsvpcConfiguration={subnets=[YOUR_SUBNET_ID],securityGroups=[YOUR_SECURITY_GROUP_ID],assignPublicIp=ENABLED}"
```

Confirm it is running:

```bash
aws ecs list-tasks \
  --cluster YOUR_CLUSTER_NAME
```

```bash
aws ecs describe-tasks \
  --cluster YOUR_CLUSTER_NAME \
  --tasks YOUR_TASK_ARN
```

### Retrieve the public IP

```bash
aws ecs describe-tasks \
  --cluster YOUR_CLUSTER_NAME \
  --tasks YOUR_TASK_ARN \
  --query 'tasks[0].attachments[0].details' \
  --output table
```

Use the network interface ID from that output:

```bash
aws ec2 describe-network-interfaces \
  --network-interface-ids YOUR_ENI_ID \
  --query 'NetworkInterfaces[0].Association.PublicIp' \
  --output text
```

### Test the IP

- `http://PUBLIC_IP:3000/`
- `http://PUBLIC_IP:3000/health`

---

## 9. Create the ALB

Create the ALB security group:

```bash
aws ec2 create-security-group \
  --group-name inner-circle-alb-sg \
  --description "Security group for Inner Circle ALB" \
  --vpc-id YOUR_VPC_ID
```

Allow HTTP ingress traffic:

```bash
aws ec2 authorize-security-group-ingress \
  --group-id YOUR_ALB_SECURITY_GROUP_ID \
  --protocol tcp \
  --port 80 \
  --cidr 0.0.0.0/0
```

Allow the ALB to reach Fargate:

```bash
aws ec2 authorize-security-group-ingress \
  --group-id YOUR_FARGATE_SECURITY_GROUP_ID \
  --protocol tcp \
  --port 3000 \
  --source-group YOUR_ALB_SECURITY_GROUP_ID
```

Create the target group:

```bash
aws elbv2 create-target-group \
  --name YOUR_TARGET_GROUP_NAME \
  --protocol HTTP \
  --port 3000 \
  --target-type ip \
  --vpc-id YOUR_VPC_ID \
  --health-check-protocol HTTP \
  --health-check-path /health \
  --health-check-port traffic-port
```

Create the ALB and its listener:

```bash
aws elbv2 create-load-balancer \
  --name inner-circle-alb \
  --subnets YOUR_SUBNET_ID_1 YOUR_SUBNET_ID_2 \
  --security-groups YOUR_ALB_SECURITY_GROUP_ID \
  --scheme internet-facing \
  --type application
```

```bash
aws elbv2 create-listener \
  --load-balancer-arn YOUR_ALB_ARN \
  --protocol HTTP \
  --port 80 \
  --default-actions Type=forward,TargetGroupArn=YOUR_TARGET_GROUP_ARN
```

---

## 10. Create the ECS service

Create the service to manage the task:

```bash
aws ecs create-service \
  --cluster YOUR_CLUSTER_NAME \
  --service-name YOUR_SERVICE_NAME \
  --task-definition YOUR_TASK_DEFINITION \
  --desired-count 1 \
  --launch-type FARGATE \
  --network-configuration "awsvpcConfiguration={subnets=[YOUR_SUBNET_ID],securityGroups=[YOUR_FARGATE_SECURITY_GROUP_ID],assignPublicIp=ENABLED}" \
  --load-balancers "targetGroupArn=YOUR_TARGET_GROUP_ARN,containerName=YOUR_CONTAINER_NAME,containerPort=3000"
```

Confirm the service is running:

```bash
aws ecs describe-services \
  --cluster inner-circle-cluster \
  --services inner-circle-service \
  --query 'services[0].[status,runningCount,desiredCount,pendingCount]' \
  --output table
```

Desired output:

| Field | Value |
|---|---|
| Service | `ACTIVE` |
| Running | `1` |
| Desired | `1` |
| Pending | `0` |

Confirm target health:

```bash
aws elbv2 describe-target-health \
  --target-group-arn YOUR_TARGET_GROUP_ARN
```

Test the ALB:

```bash
curl http://YOUR_ALB_DNS_NAME/
curl http://YOUR_ALB_DNS_NAME/health
```

Once confirmed working, remove the temporary rule that allowed `0.0.0.0/0` to reach Fargate on port 3000:

```bash
aws ec2 revoke-security-group-ingress \
  --group-id YOUR_FARGATE_SECURITY_GROUP_ID \
  --protocol tcp \
  --port 3000 \
  --cidr 0.0.0.0/0
```

Retest your ALB DNS name to be sure it still works.

---

## 11. Add DynamoDB

### Create the table

```bash
aws dynamodb create-table \
    --table-name YOUR_TABLE_NAME \
    --attribute-definitions AttributeName=memberId,AttributeType=S \
    --key-schema AttributeName=memberId,KeyType=HASH \
    --billing-mode PAY_PER_REQUEST
```

### Create the ECS task role

The trust policy from the execution role still applies, so I reused the same document:

```bash
aws iam create-role \
  --role-name YOUR_TASK_ROLE_NAME \
  --assume-role-policy-document file://ecs-task-trust-policy.json
```

### Create the DynamoDB least-privilege policy

Create the policy JSON document (`inner-circle-dynamodb-policy.json`), then:

```bash
aws iam create-policy \
  --policy-name YOUR_DYNAMODB_POLICY_NAME \
  --policy-document file://inner-circle-dynamodb-policy.json
```

Attach the policy to the task role:

```bash
aws iam attach-role-policy \
  --role-name YOUR_TASK_ROLE_NAME \
  --policy-arn YOUR_POLICY_ARN
```

### Add DynamoDB to the app

Add the AWS SDK:

```bash
npm install @aws-sdk/client-dynamodb @aws-sdk/lib-dynamodb
```

Then modify `app.js` to use DynamoDB.

### Verify the app runs locally

```bash
npm start
curl http://localhost:3000/health
curl http://localhost:3000/members
```

The last command tests the empty DynamoDB table. Expected output: `{"members":[]}`

Create the first member:

```bash
curl -X POST http://localhost:3000/members \
  -H "Content-Type: application/json" \
  -d '{"memberId":"001","name":"Test Member","email":"test@example.com"}'
```

Test:

```bash
curl http://localhost:3000/members
curl http://localhost:3000/members/001
```

### Rebuild, push and redeploy

Rebuild the Docker image:

```bash
docker build -t YOUR_IMAGE_NAME:2.0 .
```

Tag the image:

```bash
docker tag YOUR_IMAGE_NAME:2.0 \
  YOUR_ACCOUNT_ID.dkr.ecr.us-east-1.amazonaws.com/inner-circle:2.0
```

Push the image to ECR:

```bash
docker push \
  YOUR_ACCOUNT_ID.dkr.ecr.us-east-1.amazonaws.com/inner-circle:2.0
```

In the task definition JSON file, add the task role ARN and change the image to `2.0`, then register the new revision:

```bash
aws ecs register-task-definition \
  --cli-input-json file://inner-circle-task-definition.json
```

Update the ECS service:

```bash
aws ecs update-service \
  --cluster inner-circle-cluster \
  --service inner-circle-service \
  --task-definition inner-circle:2
```

Test the ALB again:

```bash
curl http://YOUR_ALB_DNS_NAME/members
```

---

## 12. Move Fargate into the private subnets

Start by creating your VPC endpoints. The endpoint set:

| Service | Endpoint type | Purpose |
|---|---|---|
| S3 | Gateway | ECR image layer storage |
| ECR API | Interface | ECR API |
| ECR DKR | Interface | Docker image registry |
| CloudWatch Logs | Interface | ECS container logs |
| DynamoDB | Gateway | Application database |

> **Note:** I already had an S3 gateway endpoint from another project, so I skipped that one.

### Create the endpoint security group and add an inbound rule

```bash
aws ec2 create-security-group \
  --group-name inner-circle-vpc-endpoints-sg \
  --description "Security group for Inner Circle VPC interface endpoints" \
  --vpc-id YOUR_VPC_ID
```

```bash
aws ec2 authorize-security-group-ingress \
  --group-id YOUR_ENDPOINT_SG_ID \
  --protocol tcp \
  --port 443 \
  --source-group YOUR_FARGATE_SG_ID
```

### Create the ECR and CloudWatch Logs endpoints

```bash
aws ec2 create-vpc-endpoint \
  --vpc-id YOUR_VPC_ID \
  --vpc-endpoint-type Interface \
  --service-name com.amazonaws.us-east-1.ecr.api \
  --subnet-ids \
    YOUR_PRIVATE_SUBNET_1A \
    YOUR_PRIVATE_SUBNET_1B \
  --security-group-ids YOUR_ENDPOINT_SG_ID \
  --private-dns-enabled
```

```bash
aws ec2 create-vpc-endpoint \
  --vpc-id YOUR_VPC_ID \
  --vpc-endpoint-type Interface \
  --service-name com.amazonaws.us-east-1.ecr.dkr \
  --subnet-ids \
    YOUR_PRIVATE_SUBNET_1A \
    YOUR_PRIVATE_SUBNET_1B \
  --security-group-ids YOUR_ENDPOINT_SG_ID \
  --private-dns-enabled
```

```bash
aws ec2 create-vpc-endpoint \
  --vpc-id YOUR_VPC_ID \
  --vpc-endpoint-type Interface \
  --service-name com.amazonaws.us-east-1.logs \
  --subnet-ids \
    YOUR_PRIVATE_SUBNET_1A \
    YOUR_PRIVATE_SUBNET_1B \
  --security-group-ids YOUR_ENDPOINT_SG_ID \
  --private-dns-enabled
```

### Create the DynamoDB endpoint

```bash
aws ec2 create-vpc-endpoint \
  --vpc-id YOUR_VPC_ID \
  --vpc-endpoint-type Gateway \
  --service-name com.amazonaws.us-east-1.dynamodb \
  --route-table-ids \
    YOUR_PRIVATE_ROUTE_TABLE_1 \
    YOUR_PRIVATE_ROUTE_TABLE_2
```

### Verify creation

```bash
aws ec2 describe-vpc-endpoints \
  --filters \
    "Name=vpc-id,Values=YOUR_VPC_ID" \
    "Name=service-name,Values=com.amazonaws.us-east-1.ecr.api,com.amazonaws.us-east-1.ecr.dkr,com.amazonaws.us-east-1.logs,com.amazonaws.us-east-1.dynamodb" \
  --query 'VpcEndpoints[*].[VpcEndpointId,ServiceName,VpcEndpointType,State,PrivateDnsEnabled,SubnetIds]' \
  --output json
```

### Update the ECS service

```bash
aws ecs update-service \
  --cluster inner-circle-cluster \
  --service inner-circle-service \
  --network-configuration 'awsvpcConfiguration={subnets=[YOUR_PRIVATE_SUBNET_1A,YOUR_PRIVATE_SUBNET_1B],securityGroups=[YOUR_FARGATE_SG_ID],assignPublicIp=DISABLED}'
```

Query the network config to confirm `"assignPublicIp": "DISABLED"`:

```bash
aws ecs describe-services \
  --cluster inner-circle-cluster \
  --services inner-circle-service \
  --query 'services[0].networkConfiguration.awsvpcConfiguration' \
  --output json
```

### Retest your application

```bash
curl http://YOUR_ALB_DNS_NAME/members
curl http://YOUR_ALB_DNS_NAME/health
```

---

## 13. ECR image scanning

### Basic scanning

Inspect the repository config to make sure `scanOnPush` is `true`:

```bash
aws ecr describe-repositories \
  --repository-names inner-circle \
  --query 'repositories[0].[repositoryName,repositoryUri,imageScanningConfiguration.scanOnPush,encryptionConfiguration]' \
  --output table
```

If it is not enabled (like mine), run:

```bash
aws ecr put-image-scanning-configuration \
  --repository-name inner-circle \
  --image-scanning-configuration scanOnPush=true
```

Enabling scan-on-push doesn't retroactively scan an image you already pushed, so start a scan manually:

```bash
aws ecr start-image-scan \
  --repository-name inner-circle \
  --image-id imageTag=2.0
```

After a bit, check the results:

```bash
aws ecr describe-image-scan-findings \
  --repository-name inner-circle \
  --image-id imageTag=2.0 \
  --query '{ScanStatus: imageScanStatus, SeverityCounts: imageScanFindings.findingSeverityCounts}' \
  --output json
```

This was my result. Now we have to enable enhanced scanning, which uses Amazon Inspector *tears*:

```json
"ScanStatus": {
    "status": "FAILED",
    "description": "Number of vulnerabilities for this image exceeds the maximum supported with Basic Scanning. Please upgrade to Enhanced Scanning to cover all vulnerabilities in the image."
}
```

### Enable enhanced scanning

```bash
aws ecr put-registry-scanning-configuration \
  --scan-type ENHANCED \
  --rules '[
    {
      "scanFrequency": "CONTINUOUS_SCAN",
      "repositoryFilters": [
        {
          "filter": "inner-circle",
          "filterType": "WILDCARD"
        }
      ]
    }
  ]'
```

Give it some time, then re-run the findings command:

```bash
aws ecr describe-image-scan-findings \
  --repository-name inner-circle \
  --image-id imageTag=2.0 \
  --query '{ScanStatus: imageScanStatus, SeverityCounts: imageScanFindings.findingSeverityCounts}' \
  --output json
```

### Working through the findings

Found some vulnerabilities. Let's do some security exercises. This is pretty much the idea, a risk-based approach to vulnerability management:

```text
Finding
   ↓
Affected package
   ↓
Where did the package come from?
   ↓
Is there a fix?
   ↓
Can we upgrade?
   ↓
Does upgrading break the application?
   ↓
Rebuild
   ↓
Rescan
   ↓
Compare findings
```

Inspect the critical findings:

```bash
aws ecr describe-image-scan-findings \
  --repository-name inner-circle \
  --image-id imageTag=2.0 \
  --query 'imageScanFindings.enhancedFindings[?severity==`CRITICAL`].[packageVulnerabilityDetails.vulnerabilityId,packageVulnerabilityDetails.packageName,packageVulnerabilityDetails.packageVersion,packageVulnerabilityDetails.fixedInVersion,title]' \
  --output table
```

Check out [Security-Documentation.md](Security-Documentation.md) for the full write-up.

### Deploy the rebuilt image

Push the new image to ECR and update the task definition, then update the ECS service:

```bash
aws ecs update-service \
    --cluster inner-circle-cluster \
    --service inner-circle-service \
    --task-definition arn:aws:ecs:us-east-1:YOUR_ACCOUNT_ID:task-definition/inner-circle:3
```

Inspect task health:

```bash
aws ecs describe-tasks \
  --cluster inner-circle-cluster \
  --tasks YOUR_TASK_ID \
  --query 'tasks[0].{taskArn:taskArn,lastStatus:lastStatus,desiredStatus:desiredStatus,healthStatus:healthStatus,taskDefinition:taskDefinitionArn,containers:containers[*].{name:name,lastStatus:lastStatus,healthStatus:healthStatus,exitCode:exitCode,reason:reason}}' \
  --output json
```

### Add a container health check

I made a change to my task definition: I added a health check for the container and redeployed it.

```bash
aws ecs register-task-definition \
  --cli-input-json file://inner-circle-task-definition.json
```

Check container health:

```bash
aws ecs describe-tasks \
  --cluster inner-circle-cluster \
  --tasks YOUR_NEW_TASK_ARN \
  --query 'tasks[0].{lastStatus:lastStatus,healthStatus:healthStatus,containers:containers[*].healthStatus}' \
  --output json
```

### Stop the manually created task

```bash
aws ecs stop-task \
  --cluster inner-circle-cluster \
  --task YOUR_TASK_ID \
  --reason "Superseded by inner-circle:4, cleaning up manually-started task"
```

---

## 14. Tighten the DynamoDB policy

The DynamoDB policy was tightened to least privilege, since the app only calls:

- `ScanCommand` (`GET /members`)
- `PutCommand` (`POST /members`)
- `GetCommand` (`GET /members/:id`)

```bash
aws iam create-policy-version \
  --policy-arn arn:aws:iam::YOUR_ACCOUNT_ID:policy/InnerCircleDynamoDBPolicy \
  --policy-document file://inner-circle-dynamodb-policy.json \
  --set-as-default
```

> **Note:** This command was used because the policy is a managed policy. Inline policies are updated with `put-role-policy` instead.

Retest the application across those three endpoints.

---

## 15. Secrets Manager

Our app has no secrets written into it, and DynamoDB auth is IAM-based rather than credential-based. So let's create a placeholder:

```bash
aws secretsmanager create-secret \
  --name inner-circle/internal-api-key \
  --description "Internal API key for inner-circle protected routes (placeholder for future auth)" \
  --secret-string '{"INTERNAL_API_KEY":"replace-with-a-real-generated-key"}'
```

Generate something realistic rather than a dummy string, so it exercises real formatting. I used:

```bash
openssl rand -hex 32
```

### Create a policy document for this secret

Create a JSON file defining the secret access policy and attach it to your `ecsTaskExecutionRole`:

```bash
aws iam put-role-policy \
  --role-name ecsTaskExecutionRole \
  --policy-name InnerCircleSecretsAccess \
  --policy-document file://internal-api-secrets-policy.json
```

### Verify the deployment

```bash
aws iam get-role-policy \
  --role-name ecsTaskExecutionRole \
  --policy-name InnerCircleSecretsAccess \
  --query 'PolicyDocument'
```

### Write the secret into the task definition

Create a `secrets` block and define `name` and `valueFrom`. Then register the new revision and update the service.

### Troubleshooting: missing Secrets Manager endpoint

I kept getting a `ResourceInitializationError` because the task was trying to call Secrets Manager and had no network path to it. The fix was creating a Secrets Manager VPC endpoint:

```bash
aws ec2 create-vpc-endpoint \
  --vpc-id YOUR_VPC_ID \
  --service-name com.amazonaws.us-east-1.secretsmanager \
  --vpc-endpoint-type Interface \
  --subnet-ids YOUR_PRIVATE_SUBNET_1A YOUR_PRIVATE_SUBNET_1B \
  --security-group-ids YOUR_ENDPOINT_SG_ID \
  --private-dns-enabled
```

---

## 16. ALB hardening

Inspect the ALB attributes:

```bash
aws elbv2 describe-load-balancer-attributes \
  --load-balancer-arn YOUR_ALB_ARN \
  --output table
```

Inspect the listener:

```bash
aws elbv2 describe-listeners \
  --load-balancer-arn YOUR_ALB_ARN \
  --output json
```

Inspect the security group:

```bash
aws ec2 describe-security-groups \
  --group-ids YOUR_ALB_SG_ID \
  --query 'SecurityGroups[0].IpPermissions' \
  --output json
```

### Enable deletion protection

```bash
aws elbv2 modify-load-balancer-attributes \
  --load-balancer-arn YOUR_ALB_ARN \
  --attributes Key=deletion_protection.enabled,Value=true
```

### Drop invalid header fields

```bash
aws elbv2 modify-load-balancer-attributes \
  --load-balancer-arn YOUR_ALB_ARN \
  --attributes Key=routing.http.drop_invalid_header_fields.enabled,Value=true
```

### Enable S3 access logging

Create the bucket:

```bash
aws s3api create-bucket \
  --bucket inner-circle-alb-logs-YOUR_ACCOUNT_ID \
  --region us-east-1
```

Create the log bucket policy (`alb-logs-bucket-policy.json`) and attach it to the bucket:

```bash
aws s3api put-bucket-policy \
  --bucket inner-circle-alb-logs-YOUR_ACCOUNT_ID \
  --policy file://alb-logs-bucket-policy.json
```

Enable logging on the ALB and point it at the bucket:

```bash
aws elbv2 modify-load-balancer-attributes \
  --load-balancer-arn YOUR_ALB_ARN \
  --attributes \
    Key=access_logs.s3.enabled,Value=true \
    Key=access_logs.s3.bucket,Value=inner-circle-alb-logs-YOUR_ACCOUNT_ID
```

Reconfirm it all worked:

```bash
aws elbv2 describe-load-balancer-attributes \
  --load-balancer-arn YOUR_ALB_ARN \
  --output table
```

After about 5 minutes, check for log files:

```bash
aws s3 ls s3://inner-circle-alb-logs-YOUR_ACCOUNT_ID/AWSLogs/YOUR_ACCOUNT_ID/ --recursive
```

You can go a step further to make sure your bucket isn't exposed:

```bash
aws s3api get-public-access-block \
  --bucket inner-circle-alb-logs-YOUR_ACCOUNT_ID
```

---

## 17. ECS autoscaling

Register the ECS service as a scalable target:

```bash
aws application-autoscaling register-scalable-target \
  --service-namespace ecs \
  --resource-id service/inner-circle-cluster/inner-circle-service \
  --scalable-dimension ecs:service:DesiredCount \
  --min-capacity 1 \
  --max-capacity 3
```

Define and apply the scaling policies you prefer (CPU and memory here):

```bash
aws application-autoscaling put-scaling-policy \
  --service-namespace ecs \
  --resource-id service/inner-circle-cluster/inner-circle-service \
  --scalable-dimension ecs:service:DesiredCount \
  --policy-name inner-circle-cpu-scaling \
  --policy-type TargetTrackingScaling \
  --target-tracking-scaling-policy-configuration file://cpu-scaling-policy.json
```

```bash
aws application-autoscaling put-scaling-policy \
  --service-namespace ecs \
  --resource-id service/inner-circle-cluster/inner-circle-service \
  --scalable-dimension ecs:service:DesiredCount \
  --policy-name inner-circle-memory-scaling \
  --policy-type TargetTrackingScaling \
  --target-tracking-scaling-policy-configuration file://memory-scaling-policy.json
```

Confirm the policies:

```bash
aws application-autoscaling describe-scaling-policies \
  --service-namespace ecs \
  --resource-id service/inner-circle-cluster/inner-circle-service \
  --output json
```

Confirm the scalable target:

```bash
aws application-autoscaling describe-scalable-targets \
  --service-namespace ecs \
  --resource-ids service/inner-circle-cluster/inner-circle-service \
  --output json
```

---

## 18. Terraform

Confirm Terraform is installed:

```bash
terraform -version
```

### Create the Terraform state bucket

```bash
aws s3api create-bucket \
  --bucket inner-circle-terraform-state-YOUR_ACCOUNT_ID \
  --region us-east-1
```

Enable versioning, which makes it possible to roll back to a previous known good state if something breaks:

```bash
aws s3api put-bucket-versioning \
  --bucket inner-circle-terraform-state-YOUR_ACCOUNT_ID \
  --versioning-configuration Status=Enabled
```

Block public access:

```bash
aws s3api put-public-access-block \
  --bucket inner-circle-terraform-state-YOUR_ACCOUNT_ID \
  --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
```

Enable encryption:

```bash
aws s3api put-bucket-encryption \
  --bucket inner-circle-terraform-state-YOUR_ACCOUNT_ID \
  --server-side-encryption-configuration '{
    "Rules": [{"ApplyServerSideEncryptionByDefault": {"SSEAlgorithm": "AES256"}}]
  }'
```

### Scaffold the Terraform project

```bash
mkdir -p terraform/bootstrap
cd terraform/bootstrap
```

Create `versions.tf`, `providers.tf` and `import.sh`.

> **Note:** State locking prevents two `terraform apply` runs from corrupting state if they run simultaneously. Modern Terraform (1.10+) supports native S3 locking without needing a separate DynamoDB table.

### S3

Create `s3.tf` in the same `terraform/bootstrap` directory and define all the ALB log bucket configs so they match what is already running. Define the imports for every resource in `import.sh`.

### ECR

Confirm the config so your HCL matches exactly what you have:

```bash
aws ecr describe-repositories \
  --repository-names inner-circle \
  --output json
```

Create an `ecr.tf` file.

### Enhanced scanning

Pull the registry configs:

```bash
aws ecr describe-registry \
  --query 'registryId' \
  --output text
```

```bash
aws ecr get-registry-scanning-configuration \
  --output json
```

Add the config from the second output to `ecr.tf`.

> **Note:** Registry-level resources import using the account/registry ID, not a resource name.

### Networking

By now you should understand why these are needed. Pull the current state first:

```bash
aws ec2 describe-vpcs \
  --vpc-ids YOUR_VPC_ID \
  --output json
```

```bash
aws ec2 describe-subnets \
  --filters "Name=vpc-id,Values=YOUR_VPC_ID" \
  --query 'Subnets[*].{SubnetId:SubnetId,CidrBlock:CidrBlock,AZ:AvailabilityZone,MapPublicIp:MapPublicIpOnLaunch,Tags:Tags}' \
  --output json
```

```bash
aws ec2 describe-route-tables \
  --filters "Name=vpc-id,Values=YOUR_VPC_ID" \
  --output json
```

```bash
aws ec2 describe-internet-gateways \
  --filters "Name=attachment.vpc-id,Values=YOUR_VPC_ID" \
  --output json
```

```bash
aws ec2 describe-security-groups \
  --filters "Name=vpc-id,Values=YOUR_VPC_ID" \
  --output json
```

```bash
aws ec2 describe-vpc-endpoints \
  --filters "Name=vpc-id,Values=YOUR_VPC_ID" \
  --output json
```

Create a `network.tf` and a `vpc_endpoints.tf` file.

> **Import gotchas:**
>
> - If your main route table is the default one auto-created by AWS alongside the VPC, you can't create or destroy it with a normal `aws_route_table` resource. Terraform has a dedicated resource for this: `aws_default_route_table`. It is imported using the **VPC ID**, not the route table ID.
> - If your default security group isn't used by your infrastructure or app, it's better to leave it unmanaged.
> - Route table associations are imported using the format `subnet ID/route table ID` or `gateway ID/route table ID`.

### Plan

Run this at this point if you wish:

```bash
terraform plan
```

The expected output is:

```text
No changes. Your infrastructure matches the configuration.
Terraform has compared your real infrastructure against your configuration and found no differences, so no changes are needed.
```

You can run `terraform state list` as a sanity check if you wish.

### IAM

As usual, get the current state first.

Task role: attached managed policies and trust policy:

```bash
aws iam get-role --role-name inner-circle-task-role --output json
aws iam list-attached-role-policies --role-name inner-circle-task-role --output json
aws iam list-role-policies --role-name inner-circle-task-role --output json
```

Customer-managed DynamoDB policy:

```bash
aws iam get-policy --policy-arn arn:aws:iam::YOUR_ACCOUNT_ID:policy/InnerCircleDynamoDBPolicy --output json
aws iam get-policy-version \
  --policy-arn arn:aws:iam::YOUR_ACCOUNT_ID:policy/InnerCircleDynamoDBPolicy \
  --version-id $(aws iam get-policy --policy-arn arn:aws:iam::YOUR_ACCOUNT_ID:policy/InnerCircleDynamoDBPolicy --query 'Policy.DefaultVersionId' --output text) \
  --output json
```

Any inline policies on the task role:

```bash
aws iam get-role-policy \
  --role-name inner-circle-task-role \
  --policy-name InnerCircleExecuteCommandAccess \
  --output json
```

Execution role:

```bash
aws iam get-role --role-name ecsTaskExecutionRole --output json
aws iam list-attached-role-policies --role-name ecsTaskExecutionRole --output json
aws iam list-role-policies --role-name ecsTaskExecutionRole --output json
aws iam get-role-policy \
  --role-name ecsTaskExecutionRole \
  --policy-name InnerCircleSecretsAccess \
  --output json
```

Create `iam.tf`. Because IAM tends to be finicky, run `terraform plan` at this point.

### Secrets Manager

Get the current secret metadata:

```bash
aws secretsmanager describe-secret \
  --secret-id inner-circle/internal-api-key \
  --output json
```

Get the value:

```bash
aws secretsmanager get-secret-value \
  --secret-id inner-circle/internal-api-key \
  --query 'SecretString' \
  --output text
```

Then:

1. Add a `variables.tf` for the secret value.
2. Create your `terraform.tfvars` file for the secret. Make sure it is listed in your `.gitignore` and never committed.
3. Add the resources to `secrets.tf`.
4. Import both resources and run `terraform plan`.

### ECS and ALB

Because this portion is a lot, import these one at a time so any drift is easy to isolate and fix.

```bash
aws ecs describe-clusters \
  --clusters inner-circle-cluster \
  --output json
```

```bash
aws ecs describe-task-definition \
  --task-definition inner-circle:5 \
  --output json
```

```bash
aws ecs describe-services \
  --cluster inner-circle-cluster \
  --services inner-circle-service \
  --output json
```

```bash
aws elbv2 describe-target-groups \
  --names inner-circle-tg \
  --output json
```

```bash
aws elbv2 describe-load-balancers \
  --names inner-circle-alb \
  --output json
```

```bash
aws elbv2 describe-listeners \
  --load-balancer-arn YOUR_ALB_ARN \
  --output json
```

Create `alb.tf` and `ecs.tf`, then import and plan.

### Autoscaling

Create `autoscaling.tf` and plan.

---

## 19. GitHub Actions

### Create the OIDC identity provider

```bash
aws iam create-open-id-connect-provider \
  --url https://token.actions.githubusercontent.com \
  --client-id-list sts.amazonaws.com \
  --thumbprint-list 6938fd4d98bab03faadb97b34396831e3780aea1
```

### Create the role

Create a GitHub Actions trust policy scoped to your exact repo (`github-actions-trust-policy.json`), then create the role:

```bash
aws iam create-role \
  --role-name github-actions-inner-circle \
  --assume-role-policy-document file://github-actions-trust-policy.json
```

Create the permissions policy for the role (`github-actions-policy.json`) and attach it:

```bash
aws iam put-role-policy \
  --role-name github-actions-inner-circle \
  --policy-name InnerCircleGithubActionsDeploy \
  --policy-document file://github-actions-policy.json
```

### Give CI the Terraform secret

Because `terraform.tfvars` is git-ignored, CI has no way of seeing it, and the `internal_api_key` variable has to have a value. The fix is to store the actual value as a GitHub Actions secret (encrypted, never shown in logs, never visible in the repo) and wire it in through an environment variable. I'm not sure this is the best option, but it's what we're going with for now.

Add the secret to your GitHub repo using the GitHub CLI:

```bash
gh secret set INTERNAL_API_KEY --repo YOUR_GITHUB_USERNAME/aws-projects
```

That will prompt you to paste the value interactively.

Or via the GitHub web UI:

1. Go to your repo on GitHub, then **Settings** → **Secrets and variables** → **Actions**
2. Click **New repository secret**
3. Name: `INTERNAL_API_KEY`
4. Value: paste the actual key from your local `terraform.tfvars`
5. Save

### Pass the secret to both Terraform jobs

Add this `env` block just before `steps:` in both the `terraform-plan` and `terraform-apply` jobs:

```yaml
env:
  TF_VAR_internal_api_key: ${{ secrets.INTERNAL_API_KEY }}
```

### First run: use a branch, not `main`

Normally you would run:

```bash
git commit -m "add GitHub Actions CI/CD pipeline"
git push origin main
```

> **Important:** With the `on: push: branches: [main]` trigger, pushing directly to `main` immediately kicks off the entire pipeline, including `terraform-apply`. That would make the very first run a live test against real infrastructure, not a dry run.

I'd rather create a branch, push there, and open a PR into `main`. That triggers only `build-and-push` and `terraform-plan` (no apply), so you can see the whole pipeline work and read the plan output before anything touches real AWS resources:

```bash
git checkout -b test-ci-pipeline
git add .github/workflows/deploy.yml
git commit -m "add GitHub Actions CI/CD pipeline"
git push origin test-ci-pipeline
```

### Troubleshooting: OIDC assume-role failure

The build failed with:

```text
Error: Could not assume role with OIDC: Not authorized to perform sts:AssumeRoleWithWebIdentity
```

I double-checked everything and re-triggered the run:

```bash
git commit --allow-empty -m "trigger CI re-run"
git push origin test-ci-pipeline
```

It still failed, so I looked at CloudTrail:

```bash
aws cloudtrail lookup-events \
  --lookup-attributes AttributeKey=EventName,AttributeValue=AssumeRoleWithWebIdentity \
  --max-results 5 \
  --output json
```

This showed a mismatch between the `sub` claim in my trust policy and the `sub` claim GitHub actually sent. The cause was a change in how new GitHub repositories format OIDC `sub` claims, effective July 15, 2026. The new **immutable subject** format embeds the numeric, permanent owner ID and repo ID alongside the names. This prevents a security issue where a deleted or renamed repo's old name could be reclaimed by someone else and used to mint tokens matching an old trust policy.

```text
Old format: repo:OWNER/REPO:pull_request
New format: repo:OWNER@OWNER_ID/REPO@REPO_ID:pull_request
```

I updated the trust policy to match the new `sub` claim and re-ran the update command:

```bash
aws iam update-assume-role-policy \
  --role-name github-actions-inner-circle \
  --policy-document file://github-actions-trust-policy.json
```

### Merge

Once the build and plan pass, merge:

```bash
gh pr merge test-ci-pipeline --squash
```

---

## 20. Teardown

### Destroy

Before destroying, three things need to change so the destroy doesn't fail:

- Disable ALB deletion protection
- Add `force_destroy` so the ALB logs bucket can be emptied automatically
- Allow the ECR repo to be deleted even with images inside (`force_delete`)

Apply those changes:

```bash
terraform apply
```

Preview the destroy, then run it:

```bash
terraform plan -destroy
terraform destroy
```

### Manual cleanup (resources not managed by Terraform)

CloudWatch log group (auto-created by the awslogs driver, never imported):

```bash
aws logs delete-log-group --log-group-name /ecs/inner-circle
```

GitHub Actions IAM role and its inline policy:

```bash
aws iam delete-role-policy --role-name github-actions-inner-circle --policy-name InnerCircleGithubActionsDeploy
aws iam delete-role --role-name github-actions-inner-circle
```

OIDC provider (only if you're not using GitHub OIDC for anything else):

```bash
aws iam delete-open-id-connect-provider --open-id-connect-provider-arn arn:aws:iam::YOUR_ACCOUNT_ID:oidc-provider/token.actions.githubusercontent.com
```

Terraform state bucket itself (it's versioned, so all versions must be deleted first):

```bash
aws s3api delete-objects --bucket inner-circle-terraform-state-YOUR_ACCOUNT_ID \
  --delete "$(aws s3api list-object-versions --bucket inner-circle-terraform-state-YOUR_ACCOUNT_ID --output json --query '{Objects: Versions[].{Key:Key,VersionId:VersionId}}')"
aws s3api delete-bucket --bucket inner-circle-terraform-state-YOUR_ACCOUNT_ID
```

### Final sanity check

```bash
aws resourcegroupstaggingapi get-resources --region us-east-1 --output json | grep -i inner-circle
```

This should return empty.

### Disable GitHub Actions

Keep the workflow file for reference, but move it out of the folder GitHub watches:

```bash
mkdir -p .github/workflows-disabled
git mv .github/workflows/deploy.yml .github/workflows-disabled/deploy.yml
git commit -m "Disable CI/CD workflow after infra teardown (kept for reference)"
git push origin main
```