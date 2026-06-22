# Design — procal-infra CI/CD pipeline (Bitbucket Pipelines)

_Date: 2026-06-22 · Status: approved (design), pending implementation plan_

## Goal

Stand up the real infra CI/CD for `procal-infra` (Bitbucket repo
`academytools/procal-infra-5`): validate + plan every PR, and apply changes on
merge to `main` with manual gates on the riskiest tiers. Replaces the ad-hoc
local applies we've been doing, while keeping the proven OIDC trust chain.

## Decisions (from brainstorming)

| # | Decision |
|---|----------|
| 1 | **Plan on PR, gated apply on merge** (Bitbucket-native; not Atlantis). |
| 2 | Pipeline manages **all three states in dependency order**: `shared` → `staging` → `prod`. |
| 3 | PR gates: **`fmt -check` + `validate` + `terraform test` + `tflint`**. No Trivy (deferred; intentional unencrypted RDS would be noisy). |
| 4 | On merge: **`staging` auto-applies; `shared` + `prod` require a manual click.** |
| 5 | Branch model: **feature → PR → `main`** (`main` is the only long-lived branch). |

## Context (already true in the repo)

- **OIDC trust is proven.** The existing `infra-oidc-smoke` custom pipeline assumes
  the mentor-owned `learner-atlantis-role` (arn `…:role/learner-atlantis-role`)
  via Bitbucket OIDC and reaches the S3 state bucket. That role has **no
  permissions boundary** → it can do Route 53 / KMS / everything the boundaried
  learner roles can't. It is **not assumable locally** (Bitbucket-OIDC trust
  only), which is exactly why the pipeline is the right place for full applies.
- **State**: each config has its own S3 state (`procal/<dir>/terraform.tfstate`
  in `group5-procal-tfbucket`) with **S3-native locking** (`use_lockfile`, no
  DynamoDB). Concurrent-apply corruption is protected by the lock.
- **Config is committed, not secret.** `envs/<env>/<env>.auto.tfvars` are
  committed (non-secret). The DB master password is generated at apply time and
  written to Secrets Manager; it lives in the (encrypted, access-controlled)
  state bucket. So **no pipeline secret variables are required.**
- **Providers**: aws ~> 5 and hashicorp/random (in the env lockfiles).
- `required_version >= 1.10`; the smoke step uses `hashicorp/terraform:1.15.6`.

## Architecture

Single `bitbucket-pipelines.yml` plus one `.tflint.hcl` config. The OIDC auth +
terraform commands are **inlined in each AWS-touching step** — same style as the
existing `infra-oidc-smoke` step — repeated per config dir. No helper script
(decision: keep the auth visible inline rather than behind a wrapper). Offline
gates (`fmt`, `validate`, `test`, `tflint`) run inline too, with `-backend=false`
/ no creds.

- **`.tflint.hcl`** — tflint config (terraform + aws rulesets).

### Inline AWS step (shape)

Each plan/apply step repeats the OIDC dance from the smoke step, e.g. a plan step:

```yaml
- step:
    name: plan-shared
    oidc: true
    script:
      - echo "$BITBUCKET_STEP_OIDC_TOKEN" > /tmp/web-identity-token
      - export AWS_ROLE_ARN=arn:aws:iam::092201262369:role/learner-atlantis-role
      - export AWS_WEB_IDENTITY_TOKEN_FILE=/tmp/web-identity-token
      - export AWS_REGION=ap-southeast-3
      - cd terraform/shared
      - terraform init -input=false
      - terraform plan -input=false -no-color      # apply step: terraform apply -input=false -no-color -auto-approve
```

The four OIDC/export lines are identical across steps; a YAML anchor MAY be used
to DRY them if it reads cleanly, but inlining verbatim per step is acceptable and
matches the smoke step.

## Pipelines

### A. `pull-requests` (any PR → `main`) — read-only

Fail-fast gates, then plan. Nothing here can mutate infra.

1. **lint** — `terraform fmt -recursive -check`; `tflint --recursive` (or per
   config). Offline, no creds. *(parallel with step 2)*
2. **validate + test** — `terraform validate` per config; the native
   `terraform test` suites (`modules/network`, `shared`, `modules/ci-oidc`,
   `modules/boots`, `bootstrap`) with `terraform init -backend=false`. Offline.
   *(parallel with step 1)*
3. **plan** — `oidc: true`; inline OIDC auth, then `terraform init`+`plan` for
   `terraform/shared`, then `…/envs/staging`, then `…/envs/prod`. Read-only;
   output to logs for reviewers.

### B. `branches: main` (on merge) — apply in dependency order

1. **apply-shared** — `trigger: manual`, `oidc: true`, `deployment: shared`. Inline OIDC + `terraform init`+`apply -auto-approve` for `terraform/shared`.
2. **apply-staging** — **auto**, `oidc: true`, `deployment: staging`. Inline OIDC + apply for `terraform/envs/staging`.
3. **apply-prod** — `trigger: manual`, `oidc: true`, `deployment: production`. Inline OIDC + apply for `terraform/envs/prod`.

Step sequence enforces `shared → staging → prod`. A `trigger: manual` step halts
the pipeline until a human clicks **Deploy** in the Bitbucket UI. The plan for
review was already seen on the PR; the click is the final go/no-go.

### C. `custom` (manual / break-glass)

Keep `infra-oidc-smoke`. Optionally add manual per-config `plan`/`apply` steps for
emergencies (same inline OIDC pattern).

## Bitbucket prerequisites (one-time, in the repo settings UI — not Terraform)

- **Deployment environments** named to match the `deployment:` keys. Bitbucket
  requires each environment to have a tier (Test/Staging/Production); custom names
  are allowed. Create: `shared` (Test tier), `staging` (Staging tier),
  `production` (Production tier).
- **OIDC** is already trusted (smoke step works) — no change.
- No repository/environment **secret variables** needed (config is committed).

## Out of scope (YAGNI)

- **`bootstrap`** — stays a local, run-once apply. It *creates* the state bucket
  the pipeline depends on (chicken-and-egg) and uses LOCAL state.
- **Trivy** security scanning — deferred (decision 3).
- **Plan-to-PR-comment** — nice-to-have; logs suffice for now.
- **Atlantis** — not used.

## Key caveats (documented, not bugs)

- **`apply -auto-approve`** re-plans at apply time. Reviewers vet the plan on the
  PR before merge; the manual click is the gate. *Future hardening:* pass a saved
  `-out` plan artifact from a plan step into the apply step (more precise, but a
  saved plan goes stale if state drifts before the manual click).
- **PR env plans run against the current `shared` state.** If a PR changes
  `shared`, the `staging`/`prod` plans won't reflect post-apply reality until
  `shared` is applied. Expected.
- **Image pinned** to `hashicorp/terraform:1.15.6`; bump deliberately.

## Risks & mitigations

- A bad `shared` (network) apply can break envs → manual gate + PR plan review.
- The runner has broad perms (atlantis, no boundary) → **apply only ever runs on
  `main` post-merge**, OIDC sub-pinned to this repo, and **PRs can only plan**.

## Files changed / added

- `bitbucket-pipelines.yml` — extend: add `pull-requests` + `branches.main`
  pipelines (inline OIDC per AWS step) + `caches`; keep `infra-oidc-smoke`.
- `.tflint.hcl` — new tflint config.

## Done-when

- A PR shows green `lint`, `validate+test`, and `plan` (all three configs) checks.
- Merging to `main` auto-applies `staging`, and presents manual **Deploy** gates
  for `shared` and `prod` that apply successfully when clicked.
- `infra-oidc-smoke` still works; `bootstrap` remains local.
