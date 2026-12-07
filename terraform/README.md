# Terraform: automated EC2 provisioning (Phase 1)

This directory creates **one** EC2 instance, `taskmanager-automated`, through
Jenkins: plan → manual approval → apply of the saved plan → verification.
Docker deployment to EC2 (Ansible) is Phase 2 and not implemented yet.

| Item | Value |
|---|---|
| State (this config) | `s3://task-manager-terraform-state-741796256799/task-manager/automated/terraform.tfstate` |
| Original state (kept, not used here) | `s3://task-manager-terraform-state-741796256799/task-manager/terraform.tfstate` |
| Locking | S3 lock file (`use_lockfile = true`), `.tflock` next to the state |
| Reused, read-only | VPC, subnet, security group, key pair, AMI |
| Never touched | `i-0916ecf82fe9db042` (taskmanagement-test, imported, stopped), `i-0a4524131d207ffe2` (HB Assistant) |
| AWS identities | Plan/verify: IAM user `task-manager-jenkins` (Jenkins credential `task-manager-aws`). Apply only: IAM user `task-manager-terraform-apply` (Jenkins credential `task-manager-aws-apply`) |

The original, imported instance is **not** in this state, so nothing in this
configuration can change it. Its old Terraform configuration lives in Git
history (commit `513a4d9`).

## Files

| File | Purpose |
|---|---|
| `backend.tf` | Separate S3 state key for the automated instance |
| `provider.tf` | AWS provider; `allowed_account_ids` blocks other accounts |
| `main.tf` | Read-only lookups (subnet, SGs, key pair, AMI, instance type) + the instance |
| `variables.tf` | Configurable inputs with validation |
| `outputs.tf` | Instance ID, public IP/DNS, private IP, AZ |
| `scripts/check_plan.py` | Jenkins plan guard (rejects destroy/replace/forget, protected IDs, unexpected types) |
| `iam/TaskManagerTerraformPlanPolicy.json` | Replacement inline policy for `task-manager-jenkins` (read-only) |
| `iam/TaskManagerTerraformApplyPolicy.json` | Customer-managed policy for `task-manager-terraform-apply` (create only; too large for an inline policy) |

## Safety layers

1. Separate state key, and `init -reconfigure` (never `-migrate-state`).
2. `prevent_destroy = true` and `ignore_changes = [ami]` on the instance.
3. Preconditions: AMI available, EBS-backed, architecture matches the instance type, root disk ≥ AMI snapshot.
4. `allowed_account_ids`: wrong AWS account → Terraform stops.
5. Jenkins plan guard: only `aws_instance` create/update, at most one create, no delete/replace/forget, no protected instance IDs in the plan or state.
6. Duplicate guard: if the plan creates an instance, Jenkins first checks AWS for a live instance with the same Name tag.
7. Manual approval with a 30-minute timeout. Apply uses the exact saved plan, verified by SHA-256.
8. Two AWS identities. The plan key cannot create anything or write any state. The apply key is loaded only after approval and can only launch a tagged `t3.micro` in the known subnet. Neither can terminate, stop or start instances, or overwrite the original state.

## 1. Update the Jenkins tfvars credential

Jenkins → *Manage Jenkins* → *Credentials* → *System* → *Global credentials*
→ `task-manager-tfvars` → *Update* → upload a new file with this content
(a plain `terraform.tfvars` file, no credentials in it):

```hcl
aws_profile    = "task-manager"
aws_region     = "ap-southeast-2"
aws_account_id = "741796256799"

vpc_id             = "vpc-0f7835dc2b87b97e7"
subnet_id          = "subnet-0283057115dbf3717"
security_group_ids = ["sg-093a130a2af2c8121"]

ami_id                      = "ami-0331e43da0c1f186e"
instance_type               = "t3.micro"
key_name                    = "taskmanagement"
instance_name               = "taskmanager-automated"
associate_public_ip_address = true
require_imdsv2              = true

root_volume_size       = 20
root_volume_type       = "gp3"
root_volume_iops       = 3000
root_volume_throughput = 125
root_volume_encrypted  = true
```

The important change is `instance_name = "taskmanager-automated"` (the old
file had the imported instance's Name tag). Keep the credential ID unchanged.
Decide on `root_volume_size` / `root_volume_encrypted` **before** the first
apply (see "Open decisions" below).

## 2. Laptop (Windows, PowerShell)

```powershell
cd <repo>\terraform
aws login --profile task-manager
$env:AWS_PROFILE = "task-manager"

# 2a. Safety: confirm the original state exists and versioning is on.
aws s3 ls s3://task-manager-terraform-state-741796256799/task-manager/ --recursive
aws s3api get-bucket-versioning --bucket task-manager-terraform-state-741796256799
#    Optional backup OUTSIDE the repository (contains resource details):
aws s3 cp s3://task-manager-terraform-state-741796256799/task-manager/terraform.tfstate `
  "$HOME\Documents\tfstate-backup-imported-instance.tfstate"

# 2b. Verify the AMI in ap-southeast-2.
aws ec2 describe-images --region ap-southeast-2 --image-ids ami-0331e43da0c1f186e `
  --query 'Images[0].{Name:Name,State:State,Arch:Architecture,RootDevice:RootDeviceName,RootGiB:BlockDeviceMappings[0].Ebs.VolumeSize,Deprecation:DeprecationTime,Owner:OwnerId}' `
  --output table

# 2c. Confirm the new name is not used yet (expect an empty list).
aws ec2 describe-instances --region ap-southeast-2 `
  --filters "Name=tag:Name,Values=taskmanager-automated" "Name=instance-state-name,Values=pending,running,stopping,stopped" `
  --query 'Reservations[].Instances[].InstanceId'

# 2d. Edit terraform.tfvars (local, git-ignored): set
#       instance_name  = "taskmanager-automated"
#       aws_account_id = "741796256799"
#     Keep a copy of the old file OUTSIDE the repo if you want it.

# 2e. Switch this directory to the new backend WITHOUT migrating state.
terraform init -reconfigure
terraform fmt -check -recursive
terraform validate

# 2f. Plan only. Expect exactly: Plan: 1 to add, 0 to change, 0 to destroy.
terraform plan -var-file="terraform.tfvars" -lock-timeout=60s
#     Do NOT run terraform apply locally. Jenkins applies after approval.

# 2g. Optional: run the guard locally on the same plan.
terraform plan -var-file="terraform.tfvars" -out="local.tfplan"
terraform show -json local.tfplan | python3 scripts/check_plan.py `
  --protected-ids "i-0916ecf82fe9db042 i-0a4524131d207ffe2" --summary-file .tfplan-summary.txt `
  --status-file .tfplan-status --create-names-file .tfplan-create-names
Remove-Item local.tfplan, .tfplan-*
```

If the plan shows anything other than `1 to add, 0 to change, 0 to destroy`,
or mentions `i-0916ecf82fe9db042`, stop and investigate before pushing.

## 3. IAM: replace the two existing inline policies

Both users had one inline policy each, written for the original state key.
The plan policy is replaced inline (same name). The apply policy is larger than
the 2,048-character inline limit, so it becomes a customer-managed policy
(6,144-character limit, versioned) and the old inline policy is deleted.

| IAM user | Inline policy | Before | After |
|---|---|---|---|
| `task-manager-jenkins` | `TaskManagerTerraformPlanPolicy` | read old state + old lock | read **new** state + new lock; explicit deny on all state writes and EC2 changes |
| `task-manager-terraform-apply` | `TaskManagerTerraformApplyPolicy` | write old state, tag the imported instance | write **new** state; `RunInstances` only for a tagged `t3.micro` with IMDSv2 in the known subnet/SG/key/AMI; explicit deny on the original state and both protected instances |

Both documents pass `aws accessanalyzer validate-policy` with no findings.

```powershell
cd <repo>\terraform\iam
# Keep a copy of the current documents first (outside the repo):
aws iam get-user-policy --user-name task-manager-jenkins --policy-name TaskManagerTerraformPlanPolicy `
  --query PolicyDocument --output json > "$HOME\Documents\old-TaskManagerTerraformPlanPolicy.json"
aws iam get-user-policy --user-name task-manager-terraform-apply --policy-name TaskManagerTerraformApplyPolicy `
  --query PolicyDocument --output json > "$HOME\Documents\old-TaskManagerTerraformApplyPolicy.json"

# Plan user: replace the inline policy (put-user-policy overwrites it):
aws iam put-user-policy --user-name task-manager-jenkins `
  --policy-name TaskManagerTerraformPlanPolicy --policy-document file://TaskManagerTerraformPlanPolicy.json

# Apply user: create the managed policy, attach it, then delete the old inline policy:
aws iam create-policy --policy-name TaskManagerTerraformApplyPolicy `
  --policy-document file://TaskManagerTerraformApplyPolicy.json
aws iam attach-user-policy --user-name task-manager-terraform-apply `
  --policy-arn arn:aws:iam::741796256799:policy/TaskManagerTerraformApplyPolicy
aws iam delete-user-policy --user-name task-manager-terraform-apply `
  --policy-name TaskManagerTerraformApplyPolicy
```

Later changes to the apply policy: `aws iam create-policy-version --policy-arn <arn>
--policy-document file://TaskManagerTerraformApplyPolicy.json --set-as-default`.

Update the policies right before pushing the new Jenkinsfile. In between, a
build of the OLD Jenkinsfile would fail at `terraform init` (it still uses the
old key). That changes nothing, but it also skips that build's local deploy.

Rollback of IAM: `put-user-policy` again with the saved `old-*.json` files. For
the apply user, first `detach-user-policy` the managed policy, then restore the
inline one from `old-apply-policy.json`.

### Jenkins credential for the apply user

Jenkins needs the access key of `task-manager-terraform-apply`. If you do not
have its secret key saved, create a new key and deactivate the old one:

```powershell
aws iam list-access-keys --user-name task-manager-terraform-apply          # old key ID
aws iam create-access-key --user-name task-manager-terraform-apply         # shows the secret ONCE
aws iam update-access-key --user-name task-manager-terraform-apply --access-key-id <OLD_KEY_ID> --status Inactive
```

Jenkins → *Manage Jenkins* → *Credentials* → (preferably the folder/job scope,
otherwise *System* → *Global*) → *Add Credentials*:

- Kind: **Username with password**
- Username: the access key ID (`AKIA...`)
- Password: the secret access key
- ID: **`task-manager-aws-apply`** (exactly)
- Description: `AWS apply-only key (task-manager-terraform-apply)`

Never paste the secret into a chat, a file in the repo, or the build log.

## 4. University lab computer (Jenkins agent `rootless-user-agent`)

As the Jenkins agent user:

```bash
terraform version   # >= 1.10 (S3 lock file support)
aws --version       # AWS CLI v2
python3 --version   # used by scripts/check_plan.py (standard library only)
sha256sum --version
```

No other change is needed on the agent: the pipeline runs
`terraform init -reconfigure`, which re-points the existing Jenkins workspace's
`.terraform` directory at the new key without migrating anything. The local
Docker deployment directory (`DEPLOY_DIR`) is unchanged.

Optional, recommended: restrict approvers by uncommenting `submitter:` in the
Jenkinsfile approval stage.

## 5. Approving the plan in Jenkins

1. Push the reviewed changes. Run the pipeline (or let the webhook start it).
2. The `Local:` stages build, push and deploy as before.
3. Open the **AWS: Terraform Plan** stage log and check:
   - `Plan: 1 to add, 0 to change, 0 to destroy.`
   - `+ create  aws_instance.app_server (Name=taskmanager-automated)`
   - `PLAN GUARD: plan accepted (changes).` and `No existing instance named 'taskmanager-automated'.`
   - subnet / security group / key / AMI / instance type match what you expect.
4. The build pauses at **AWS: Approve Infrastructure Changes**. In the stage
   view hover the paused stage (or open *Console Output* and click the link
   under "Input requested"):
   - **Approve and apply**: applies exactly that saved plan.
   - **Abort**: build ends as ABORTED and nothing is applied.
   - No answer within 30 minutes: build is aborted and nothing is applied.
5. **AWS: Terraform Apply** prints the instance ID and public IP.
   **AWS: Verify EC2 Instance** waits for `running` and both status checks.

Later runs: the plan reports no changes, approval and apply are skipped, and
verification only reports the instance state. It never starts or stops instances.

## 6. Verification (laptop)

```powershell
cd <repo>\terraform
terraform output
$id = terraform output -raw instance_id

aws ec2 describe-instances --instance-ids $id `
  --query 'Reservations[0].Instances[0].{Id:InstanceId,State:State.Name,Type:InstanceType,PublicIp:PublicIpAddress,AZ:Placement.AvailabilityZone,Tags:Tags}' `
  --output yaml
aws ec2 describe-instance-status --instance-ids $id --include-all-instances --output table

# All instances: the imported one must still be "stopped", HB Assistant unchanged,
# exactly one "taskmanager-automated".
aws ec2 describe-instances `
  --query 'Reservations[].Instances[].{Id:InstanceId,Name:Tags[?Key==`Name`]|[0].Value,State:State.Name}' `
  --output table

# Both state files exist; the original one has an unchanged LastModified.
aws s3 ls s3://task-manager-terraform-state-741796256799/task-manager/ --recursive

# Idempotency: expect "No changes."
terraform plan -var-file="terraform.tfvars"

# SSH: the AMI is Ubuntu 26.04, so the user is "ubuntu". The security group
# (launch-wizard-2) allows port 22 only from 139.162.53.69/32; port 8080 is open to all.
ssh -i <path-to>\taskmanagement.pem ubuntu@<public-ip>
```

## 7. Rollback and troubleshooting

**Approval rejected / timed out.** Nothing was applied. Re-run the build to get a fresh plan.

**`Saved plan is stale`.** The state changed between plan and apply. Nothing was
applied. Re-run the build.

**State lock held** (`Error acquiring the state lock`). Make sure no other
Terraform run is active (Jenkins or laptop). Then, from the laptop:
`terraform force-unlock <LOCK_ID>` (the ID is in the error message). Never
force-unlock while an apply may still be running.

**`AccessDenied` / `UnauthorizedOperation`.** The message names the missing
action. The stage tells you which identity failed: Init/Plan/Verify use
`task-manager-jenkins`, Apply uses `task-manager-terraform-apply`. Add only that
action to that user's policy after review. Decode the details with
`aws sts decode-authorization-message --encoded-message <msg>` (needs `sts:DecodeAuthorizationMessage`).

**Duplicate guard failed** ("AWS already has: i-…"). An instance named
`taskmanager-automated` exists but is not in the new state (for example the
state was lost). Do not delete anything. If it is the instance a previous build
created, adopt it from the laptop:
`terraform import -var-file="terraform.tfvars" aws_instance.app_server <instance-id>`,
then `terraform plan` should show no destroy/replace.

**Plan guard rejected a delete/replace.** Usually a change to an attribute that
forces replacement (for example `root_volume_encrypted`, `subnet_id`,
`key_name`, `associate_public_ip_address`). Revert that tfvars/code change.

**Apply failed half-way.** Terraform may record the instance as *tainted*; the
next plan would want to replace it, which the guard and `prevent_destroy`
block. Inspect the instance. If it is healthy:
`terraform untaint aws_instance.app_server`. Otherwise decommission it as below.

**AMI later deregistered.** The AMI lookup fails at plan time. Set `ami_id` to a
current AMI. The running instance is not replaced (`ignore_changes = [ami]`).

**Decommission the automated instance** (deliberate; Jenkins cannot do this):
1. On a local branch, change `prevent_destroy = true` to `false`. Do not push it.
2. `terraform plan -destroy -var-file="terraform.tfvars" -out="destroy.tfplan"`.
   It must say `0 to add, 0 to change, 1 to destroy`, for the new instance ID only.
3. `terraform apply destroy.tfplan` (needs `ec2:TerminateInstances` on your laptop profile).
4. Discard the branch. Delete `destroy.tfplan`.

**Revert the code.** Decommission the instance first, then `git revert` the
commit. If you return Jenkins to the old backend key, its `init` must use
`-reconfigure` too.

**Original state recovery.** With bucket versioning enabled:
`aws s3api list-object-versions --bucket task-manager-terraform-state-741796256799 --prefix task-manager/terraform.tfstate`,
then copy the wanted version back. Otherwise use the backup from step 2a.

## Open decisions (before the first apply)

- **Root volume:** 8 GiB gp3, unencrypted (copied from the imported instance).
  Encryption cannot be changed later without replacing the instance.
  Recommended for a new server: `root_volume_encrypted = true`, and 16–20 GiB
  for Docker images, MySQL data and logs in Phase 2. Both are tfvars changes only.
- **t3.micro** has 1 GiB RAM. MySQL 8 + Node + nginx in Phase 2 will be tight
  (add swap or consider `t3.small`; the IAM policy pins `t3.micro`).
