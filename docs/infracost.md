# Infracost — cost estimation on Terraform PRs

Every pull request gets a comment showing how much the change adds/removes from
the monthly AWS bill, and the pipeline **fails if the projected total exceeds a
threshold**. This catches an accidental `r5.4xlarge` or a forgotten NAT before it
hits next month's invoice — not after.

## How it works in this repo

```
PR opened
  ├─ fmt + validate + test        (unchanged)
  ├─ tflint                       (unchanged)
  ├─ plan (shared/staging/prod)   → also exports <env>-plan.json as artifacts
  └─ infracost
        reads the 3 plan JSONs → cost breakdown → PR comment
        → exits 1 if total monthly cost > INFRACOST_MONTHLY_LIMIT_USD
```

The Infracost step **reuses the plans** the pipeline already runs (it reads the
exported plan JSON), so it does **not** re-run `terraform plan` and needs **no
AWS credentials**. Only the existing plan step uses OIDC.

Results are printed to the **build log** (not a PR comment), so **no Bitbucket
API token is required** — the only secret is the Infracost pricing key. Reviewers
read the cost table by opening the pipeline's infracost step.

Configs costed: `shared/`, `envs/staging/`, `envs/prod/` (see `infracost.yml`).
`bootstrap/` is excluded — it's just an S3 state bucket + OIDC, negligible cost.

## One-time setup (repository variables)

In Bitbucket → **Repository settings → Pipelines → Repository variables**:

| Variable | Secured? | What it is |
|---|---|---|
| `INFRACOST_API_KEY` | ✅ yes | Free key from [infracost.io](https://www.infracost.io) (`infracost auth login` locally; `infracost configure get api_key` prints it). Used for price lookups. |
| `INFRACOST_MONTHLY_LIMIT_USD` | no | Optional. The fail threshold in USD/month. Defaults to `150` if unset. |

> No Bitbucket token needed: the step logs the cost table and gates the build; it
> does not call the Bitbucket API. If you later want the table posted as a PR
> comment, add `infracost comment bitbucket` + a `BITBUCKET_INFRACOST_TOKEN`
> (repo access token with Pull requests: Write).

## Important caveats (read these)

- **List prices, not your bill.** Infracost uses public on-demand prices. This is a
  **Learners account** — credits/discounts are NOT reflected. Treat the numbers as
  *relative* ("this PR adds ~$35/mo"), not your literal cost.
- **Usage-based costs aren't included** by default (data transfer, S3 requests, NAT
  data processing, Lambda invocations). To estimate those, add an
  `infracost-usage.yml` and pass `--usage-file`. Without it, you see *resource*
  costs only — which is most of your spend here (EC2, RDS, EBS, NAT hourly).
- **What's sent to Infracost's API:** resource attributes (instance type, region,
  volume size) for pricing — **not** your state, secrets, or full code. A
  self-hosted Cloud Pricing API is available if even that's disallowed.

## Run it locally first

```sh
brew install infracost
infracost auth login                 # sets INFRACOST_API_KEY
export AWS_PROFILE=092201262369_AWS-Learners-Permission
aws sso login --profile $AWS_PROFILE

# Cost of one config (Infracost runs plan itself here):
infracost breakdown --path terraform/shared

# Cost diff vs what's deployed (what the PR comment shows):
infracost diff --path terraform/shared
```

## Tuning the threshold

Set `INFRACOST_MONTHLY_LIMIT_USD` to whatever ceiling makes sense. When a
legitimate PR genuinely needs to cross it, bump the variable (or raise it for that
PR), rather than disabling the gate.
 