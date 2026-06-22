# Design — Trivy secret scan + modules/data unit test

_Date: 2026-06-22 · Status: approved (design), pending implementation plan_

## Goal

Close the two highest-ROI test/quality gaps in the CI, and deliberately skip
integration tests. Add (1) a Trivy **secret** scanner as a PR gate, and (2) a
native `terraform test` unit suite for `modules/data` (the one untested module
with real branching logic). Both slot into the existing Bitbucket pipeline.

## Decisions (from brainstorming)

| # | Decision |
|---|----------|
| 1 | **No integration test.** `plan`-on-PR + the already-applied staging/prod give the integration signal; real-ephemeral apply/destroy is costly/slow/orphan-risky on a shared account, and live-smoke connectivity is blocked (RDS private, OpenVPN not installed). Low ROI — YAGNI. |
| 2 | **Trivy: secret scan + misconfig (tfsec) gate** — `trivy fs --scanners secret` (fail on committed creds) AND `trivy config --severity HIGH,CRITICAL --exit-code 1 --ignorefile .trivyignore` (tfsec-style IaC misconfig). _(Revised 2026-06-22: user opted into misconfig after the secret-only design.)_ Gate policy = whitelist-only: `.trivyignore` whitelists the current findings (intentional egress/public-ALB/public-subnets + KMS-blocked bucket/SNS encryption, plus deferred real fixes IMDSv2/ALB-headers/`s3:*` marked TODO); new HIGH/CRITICAL misconfig types fail the build. Run via the Trivy install script in a shell image (the `aquasec/trivy` entrypoint image silently skipped the scan in Bitbucket). |
| 3 | **Unit test scope = `modules/data` only.** Others are simple map-driven wiring (low regression risk) or already covered by validate/plan/applies. `modules/secrets` is also access-restricted. |

## Context (already true)

- CI exists on `main`: `pull-requests` (fmt + tflint + validate + `terraform test` + plan) and `branches.main` (gated applies). Per-step image override is used (terraform image vs tflint image).
- Committed `*.auto.tfvars` are **config only** — no secret values. The DB password lives in S3 state (`*.tfstate` gitignored) and Secrets Manager, **neither in the repo**. So Trivy will pass today and acts as a guard against future accidental secret/state commits.
- `modules/data` has no data sources (only resources) → a `mock_provider "aws" {}` needs **no `mock_data`**. `random_password` is the `hashicorp/random` provider, which runs for real in tests (pure compute, no creds).

## Components

### 1. Trivy secret-scan step (`bitbucket-pipelines.yml`, `pull-requests`)
- New parallel step using a **pinned** `aquasec/trivy` image.
- Command: `trivy fs --scanners secret --exit-code 1 --no-progress .` (fail the PR on any finding).
- Cache Trivy's scanner DB (`definitions.caches`) so it isn't re-downloaded each run.
- `.trivyignore` added **only if** a false positive appears (e.g. the `"…password…"` description string) — with a justifying comment.

### 2. `modules/data` unit test (`terraform/modules/data/tests/data.tftest.hcl`)
- `mock_provider "aws" {}`; a `variables` block with a minimal `databases = { rds = {...} }`, `name_prefix`, `subnet_ids`, `security_group_ids`.
- Run blocks:
  - **`kms_free_defaults`** (`command = apply`): `aws_db_instance.this["rds"].storage_encrypted == false`; `manage_master_user_password` is not `true` (null); `password == random_password.this["rds"].result`; `output.master_passwords`/`master_usernames`/`db_hosts`/`db_ports` each contain the `rds` key.
  - **`managed_password_mode`** (`command = apply`, `manage_master_user_password = true`): `manage_master_user_password == true`; `password == null`.
  - **`encryption_on`** (`command = plan`, `storage_encrypted = true`): `storage_encrypted == true`.
- Add `terraform/modules/data` to the CI `test` loop in `bitbucket-pipelines.yml`.

## What this does NOT do (honest limits)

- The mocked unit test will **not** catch provider-enforced errors (the `ConflictsWith` between `password` and `manage_master_user_password`, or KMS-not-accessible) — those surface only on a real `plan`/`apply`, which the CI `plan` step already runs. The unit test pins the module's *logic/intent*, not deploy-time validity.
- No integration test (decision 1).

## Files changed / added

- `bitbucket-pipelines.yml` — add the Trivy secret-scan step + a Trivy-DB cache def; add `terraform/modules/data` to the `terraform test` loop.
- `terraform/modules/data/tests/data.tftest.hcl` — new.
- `.trivyignore` — only if a false positive surfaces.

## Done-when

- A PR shows a green **Trivy** check (secret-scan, 0 findings) alongside the existing gates.
- `terraform test` in `modules/data` passes its 3 run blocks and is part of the CI test loop.
- No integration-test machinery added.
