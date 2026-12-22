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

## Production (company account, app.tijori.in)

Production lives in the **company AWS account**, separate from staging, so
nothing the staging account or its deploy role can do reaches production.
Every production folder signs in with the `tijori-prod` profile, and
`envs/production` refuses to run in any account but `account_id`.
Production infrastructure is HIGH RISK: an independent reviewer reads each
`terraform plan` before its `apply`, and the switch-over night follows the
checklist below. Render keeps serving users until step P8.

### P1. Sign-in (once)

```
aws configure sso --profile tijori-prod
```
Pick the **company** account and `AdministratorAccess`; region `ap-south-1`.
Each working day: `aws sso login --profile tijori-prod`.

### P2. State bucket and foundation (once)

```
cd infra/production/bootstrap
terraform init
terraform plan
terraform apply
```
Copy the `backend_hcl` output line into a new file `infra/backend-production.hcl`
(not in git). Then:
```
cd ../foundation
terraform init "-backend-config=../../backend-production.hcl"
terraform plan
terraform apply
```

### P3. The first production image

Until the Release run deploys production to AWS (after P8), copy the image
production runs today (its commit SHA is in Render's deploy history) into the
company registry once, then put that SHA in `image_tag`:
```
aws ecr get-login-password --profile tijori-prod --region ap-south-1 | docker login --username AWS --password-stdin <ecr_repository_url host>
docker pull ghcr.io/pgdhonde/tijori-backend:<sha>
docker tag ghcr.io/pgdhonde/tijori-backend:<sha> <ecr_repository_url>:<sha>
docker push <ecr_repository_url>:<sha>
```

### P4. Build it, with users still on Render

1. `cd infra/envs/production`, copy `terraform.tfvars.example` to
   `terraform.tfvars` and fill it in: `serve_from_aws = false`,
   `start_app = false`, `run_daily_jobs = false`, and `render_ips` = Render's
   IP for app.tijori.in (Render → tijori-backend → Settings → Custom Domains).
   First check Render answers through that IP:
   `curl --resolve app.tijori.in:443:<render ip> https://app.tijori.in/health`
2. Create the zone **and** its record pointing at Render, before BigRock
   hands the name over (otherwise app.tijori.in would have no address in
   between):
   ```
   terraform init "-backend-config=../../backend-production.hcl"
   terraform apply "-target=module.production.aws_route53_record.app" "-target=module.production.aws_internet_gateway.this" "-target=module.production.aws_route_table.public" "-target=module.production.aws_route_table_association.public"
   terraform output production
   ```
   (This also builds the network, its internet gateway (the load balancer
   needs it) and the load balancer the record refers to;
   nothing is started.) Check Route 53 answers with Render's IP, asking one
   of the `name_servers` directly:
   `nslookup app.tijori.in <one of the name_servers>`
3. At BigRock, at a quiet hour, in one sitting: delete the record for host
   `app` (today it points at Render) and add 4 **NS Records**, host `app`,
   one per entry in `name_servers`. Users stay on Render. Check from another
   network: `nslookup app.tijori.in` shows the Render IP, and the app works.
4. Full `terraform plan` and `terraform apply`. The certificate is checked
   and issued through Route 53 while users are still on Render.
5. Confirm the "AWS Notification - Subscription Confirmation" email.
6. Secrets Manager (Mumbai, company account) → `tijori/production/app`:
   every key from Render production, typed in the console. Compare each one
   with Render's by fingerprint only, never by pasting values anywhere else.
   `TIJORI_JWT_SECRET` must be identical, or every user is signed out.

### P5. Rehearsal (users still on Render)

1. `enable_migration_task = true` and `migration_allows_wipe = true`, then
   `terraform apply`.
2. Secrets Manager → `tijori/production/migration` → Plaintext:
   `{"SOURCE_DATABASE_URL": "<Render production database External URL>?sslmode=require"}`.
   Render → tijori-db → Access control: allow outside connections for the copy.
3. Run the `run_migration_command` output. CloudWatch → `/tijori/production/app`
   → streams `migrate/…` must end with `COPY OK: every table has the same number of rows.`
   It only reads from Render.
4. `start_app = true` (with `run_daily_jobs = false`: no reminders or emails
   to real users from a copy), `terraform apply`.
5. Test from your own computer only. Find the load balancer's IP with
   `nslookup <load balancer DNS name>`, then add the line
   `<that IP> app.tijori.in` to `C:\Windows\System32\drivers\etc\hosts`.
   Using your own test account, check sign-in, records and files, the plan
   screen, and the Partners inbox. Remove the line from the hosts file afterwards.
6. `start_app = false`, `terraform apply`.

### P6. A day before the switch-over

- Tell users about the maintenance window.
- In `terraform.tfvars`, keep `serve_from_aws = false`. The record already
  lives 60 seconds, so the switch shows within about a minute.

### P7. Switch-over night (ADR-019: weeknight, 11 pm–1 am IST)

1. Render → tijori-backend → **Suspend** (no more writes on Render). Render's
   own daily jobs stop with it; check none is left running.
2. Save `output wipe_overrides_json` as `wipe-overrides.json`, then run the
   `run_migration_wipe_command` output (empties RDS, copies again). It must
   end with `COPY OK`.
3. `start_app = true`, `terraform apply`. Check the health page through the
   hosts-file line as in P5, and sign in once.
4. **Go / no-go.** If anything is wrong, stop here: resume Render; nothing
   is lost, because no user wrote to AWS.
5. `serve_from_aws = true`, `run_daily_jobs = true`, `terraform apply`.
   app.tijori.in points at AWS within about a minute.
6. Watch for 1–2 hours: alarms, CloudWatch logs, a sign-in from the app and
   from the web, a Play notification arriving.

**Going back after step 5:** `serve_from_aws = false` and resume Render. Anything
users saved on AWS since step 5 would then have to be copied back by hand,
so decide at step 4.

### P8. Afterwards

- `enable_migration_task = false`, `migration_allows_wipe = false`,
  `terraform apply` (removes the copy task, its secret and its network rule).
  Render → tijori-db → Access control: remove the outside-access rule.
- Release workflow: "push to production" deploys to the company account's ECS
  (repository variable `AWS_PRODUCTION_ROLE_ARN` = the `deploy_role_arn`
  output) instead of Render. A separate, reviewed change.
- Keep Render's database suspended for 14 days, then delete it and the
  Render service.

### Production settings changes

Change `app_settings` (or a secret), `terraform apply`, then make the server
use the new revision: Terraform registers it but leaves the running one to
the release workflow (`ignore_changes = [task_definition]`). Either re-run
the latest production Release, or:
```
aws ecs update-service --cluster tijori-production --service tijori-production --task-definition tijori-production --force-new-deployment --profile tijori-prod --region ap-south-1
```
(The family name without a number means its newest revision.)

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

- Daily jobs use the newest task revision of the family. Production is
  protected from the staging deploy role by living in the separate company
  account (see "Production"). Recorded in ADR-019.
- A task that never starts (e.g. image pull failure) has no exit code and isn't
  covered by the job-failed email; the health alarm covers the web service.
