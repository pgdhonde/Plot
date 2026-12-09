# Tijori on AWS (ADR-019)

Terraform for the AWS Mumbai (ap-south-1) setup. Production stays on Render
until its own switch; this folder builds **staging** first.

```
bootstrap/          one-time: the S3 bucket holding Terraform state
foundation/         shared: image registry (ECR) + GitHub sign-in (OIDC)
modules/environment network, database, server, daily jobs, alarms, deploy role, copy task
envs/staging/       staging.tijori.in
```

Rules:
- Always read `terraform plan` before `terraform apply`.
- No secrets in any file here. Secret values are typed into AWS Secrets Manager in the console.
- `terraform.tfvars`, `backend.hcl` and state files never go into git (see `.gitignore`).

## 0. Tools (once)

In PowerShell (keep the quotes around `"-backend-config=…"` below: PowerShell
otherwise splits that option):

```
winget install Hashicorp.Terraform
winget install Amazon.SessionManagerPlugin
```

AWS CLI v2 is already installed. Sign-in profile (uses the access portal, no keys):

```
aws configure sso --profile tijori
```
- SSO session name: `tijori`
- SSO start URL: your AWS access portal URL
- SSO region: `ap-south-1`
- Registration scopes: press Enter
- Pick the account and `AdministratorAccess`; default region `ap-south-1`; output `json`

Each working day: `aws sso login --profile tijori`.

## 1. State bucket (once)

```
cd infra/bootstrap
terraform init
terraform plan
terraform apply
```
Copy the `backend_hcl` output line into a new file `infra/backend.hcl`.

## 2. Foundation (once)

```
cd infra/foundation
terraform init "-backend-config=../backend.hcl"
terraform plan
terraform apply
```

## 3. Staging, built but not started

1. `cd infra/envs/staging`, copy `terraform.tfvars.example` to `terraform.tfvars` and fill it in.
   `app_settings`: copy the non-secret names and values from Render's staging Environment page.
   `image_tag`: any 40-character placeholder for now.
2. ```
   terraform init "-backend-config=../../backend.hcl"
   terraform plan
   terraform apply
   ```
   Do the DNS zone first, so its name servers can go to BigRock before the
   certificate check waits for them:
   ```
   terraform apply "-target=module.staging.aws_route53_zone.app"
   terraform output staging
   ```
3. At BigRock (tijori.in → DNS Management → **NS Records**) add 4 NS records,
   host `staging`, one per entry in `name_servers`. BigRock can't hold the
   certificate's check record itself (it appends ".tijori.in" to the value);
   Route 53 holds it instead, and Terraform creates it.
   Then the full `terraform plan` and `terraform apply`. The certificate check
   finishes once BigRock's NS records are live (usually minutes).
4. Confirm the "AWS Notification - Subscription Confirmation" email for alerts.

## 4. GitHub deploys staging to AWS

In GitHub: Plot → Settings → Secrets and variables → Actions → **Variables** →
New repository variable `AWS_STAGING_ROLE_ARN` = the `deploy_role_arn` output.

From then on each Release run for `develop` pushes the image to ECR and (once
the service exists) deploys it to ECS; it no longer goes to Render staging.
Re-run the latest develop Release once now, then put its commit SHA in
`image_tag` in `terraform.tfvars`.

## 5. Secrets

Console → Secrets Manager (Mumbai) → `tijori/staging/app` → Retrieve secret value →
Set secret value → **Plaintext**, a JSON object with every key listed in the
secret's description, values copied from Render staging. For the Play and
Firebase keys, paste the whole JSON file's content as the value (as one string).
Every key must be present; use `""` for one that staging doesn't use.

## 6. Copy the staging database (ADR-019)

1. `enable_migration_task = true` in `terraform.tfvars`, then `terraform apply`.
2. Secrets Manager → `tijori/staging/migration` → Set secret value → Plaintext:
   `{"SOURCE_DATABASE_URL": "<Render staging database External URL>?sslmode=require"}`
   (Render → tijori-staging-db → Connect → External).
3. Render → tijori-staging-db → Access control: make sure outside connections are allowed
   for the copy (remove the rule again afterwards).
4. Run the `run_migration_command` output. Watch CloudWatch → Log groups →
   `/tijori/staging/app` → streams starting `migrate/`. It must end with
   `COPY OK: every table has the same number of rows.`
   It refuses to run if RDS already has tables.
5. `enable_migration_task = false`, `terraform apply` (removes the task, its secret and its network rule).

## 7. Start staging

1. `start_app = true`, `terraform apply` (starts the server, daily jobs, health alarm).
2. (`staging.tijori.in` already points at the load balancer: Route 53, set by Terraform.)
3. Check: `https://staging.tijori.in/health` and `/.well-known/tijori-release.json`.
4. Run one daily job by hand (see "Shell") to check the jobs work.

## Shell (like Render's)

```
aws ecs list-tasks --profile tijori --cluster tijori-staging --service-name tijori-staging
aws ecs execute-command --profile tijori --cluster tijori-staging --container app --interactive --command "/bin/bash" --task <task id from above>
```
Then e.g. `python -m app.cli support-list`.

## Settings changes

Change `app_settings` (or a secret), `terraform apply`, then **re-run the latest
develop Release**: the running server and the daily jobs pick up the change
from the next release's task revision.

## Known limits (staging step)

- Daily jobs use the newest task revision of the family. Before production, the
  production family must be protected from revisions registered by the staging
  deploy role (separate production account, or the deploy workflow pinning the
  schedules). Recorded in ADR-019.
- A task that never starts (e.g. image pull failure) has no exit code and isn't
  covered by the job-failed email; the health alarm covers the web service.
