# procal-infra CI/CD Pipeline Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a Bitbucket Pipelines CI/CD that plans every PR and applies on merge to `main`, with manual gates on `shared` + `prod`.

**Architecture:** One `bitbucket-pipelines.yml` with a read-only `pull-requests` pipeline (fmt + tflint + validate + `terraform test` + plan) and a `branches: main` pipeline (apply `shared` → `staging` → `prod` in order; `staging` auto, `shared` + `prod` `trigger: manual`). AWS auth is inlined per step via OIDC → `learner-atlantis-role` (no helper script). One new `.tflint.hcl`.

**Tech Stack:** Bitbucket Pipelines, Terraform 1.15.6 (`hashicorp/terraform:1.15.6`), tflint (`ghcr.io/terraform-linters/tflint` image), AWS OIDC.

## Global Constraints

- AWS account `092201262369`, region `ap-southeast-3`.
- OIDC role (verbatim): `arn:aws:iam::092201262369:role/learner-atlantis-role`.
- Terraform runner image (verbatim): `hashicorp/terraform:1.15.6`.
- **Apply runs ONLY on `main` (post-merge). PRs plan only** — never apply on an untrusted branch.
- On merge: `staging` auto-applies; `shared` + `prod` are `trigger: manual`.
- Config order is always `shared` → `staging` → `prod`.
- `bootstrap` is NOT in the pipeline (local, run-once, LOCAL state).
- Conventional Commits; append trailer `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`.
- Run `terraform fmt -recursive` before committing; pull before push.
- Set `AWS_PROFILE=092201262369_AWS-Learners-Permission` for any local AWS verification.

## File Structure

- `bitbucket-pipelines.yml` (MODIFY) — add `pull-requests` + `branches.main`; keep `custom.infra-oidc-smoke`.
- `.tflint.hcl` (CREATE) — tflint terraform + aws rulesets, at repo root.
- `docs/superpowers/specs/2026-06-22-cicd-infra-pipeline-design.md` (reference — the approved spec).

The config dir lists used throughout:
- **validate dirs:** `terraform/modules/network terraform/shared terraform/envs/staging terraform/envs/prod terraform/bootstrap`
- **test dirs:** `terraform/modules/network terraform/shared terraform/modules/ci-oidc terraform/modules/boots terraform/bootstrap`
- **plan/apply configs (ordered):** `terraform/shared terraform/envs/staging terraform/envs/prod`

---

### Task 1: tflint config + local verification

**Files:**
- Create: `.tflint.hcl`

**Interfaces:**
- Produces: a repo-root `.tflint.hcl` the pipeline's tflint step (Task 2) runs with `--recursive`.

- [ ] **Step 1: Create `.tflint.hcl`**

```hcl
# tflint config — terraform + AWS rulesets. Run: tflint --init && tflint --recursive
config {
  call_module_type = "all"
}

plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

plugin "aws" {
  enabled = true
  version = "0.31.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}
```

- [ ] **Step 2: Install tflint locally (macOS)**

Run: `brew install tflint` (or `curl -sSL https://raw.githubusercontent.com/terraform-linters/tflint/master/install_linux.sh | bash` on Linux)
Expected: `tflint --version` prints a version.

- [ ] **Step 3: Init the rulesets and run tflint recursively**

Run: `cd /Users/dedrick/Dev/procal-infra && tflint --init && tflint --recursive`
Expected: tflint downloads the aws ruleset, then exits `0` with no errors. If it reports real issues, fix them in the offending `.tf` (this is the "test"); if a rule is noisy/wrong for this repo, disable that specific rule in `.tflint.hcl` with a `rule "<name>" { enabled = false }` block and note why.

- [ ] **Step 4: Commit**

```bash
cd /Users/dedrick/Dev/procal-infra
git add .tflint.hcl
git commit -m "build(ci): add .tflint.hcl (terraform + aws rulesets)

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 2: PR pipeline — gates + read-only plan

**Files:**
- Modify: `bitbucket-pipelines.yml` (add `pipelines.pull-requests`; keep existing `custom`)

**Interfaces:**
- Consumes: `.tflint.hcl` from Task 1.
- Produces: a `pull-requests` pipeline that gates every PR. No AWS mutation.

- [ ] **Step 1: Pre-verify the offline gate commands locally (they must pass before wiring into CI)**

Run:
```bash
cd /Users/dedrick/Dev/procal-infra
terraform fmt -recursive -check terraform/
for d in terraform/modules/network terraform/shared terraform/envs/staging terraform/envs/prod terraform/bootstrap; do
  terraform -chdir="$d" init -backend=false -input=false >/dev/null && terraform -chdir="$d" validate || { echo "VALIDATE FAILED: $d"; break; }
done
```
Expected: fmt prints nothing (clean); each dir prints `Success! The configuration is valid.`

- [ ] **Step 2: Pre-verify the test suites locally**

Run:
```bash
cd /Users/dedrick/Dev/procal-infra
for d in terraform/modules/network terraform/shared terraform/modules/ci-oidc terraform/modules/boots terraform/bootstrap; do
  echo "== $d =="; terraform -chdir="$d" init -backend=false -input=false >/dev/null && terraform -chdir="$d" test || { echo "TEST FAILED: $d"; break; }
done
```
Expected: each dir ends `Success!`.

- [ ] **Step 3: Replace `bitbucket-pipelines.yml` with the full pipeline (PR + main + custom)**

Write the complete file (this single write covers Task 2 and Task 3; Task 3 verifies the `branches` block):

```yaml
# procal-infra pipelines.
#
# pull-requests: read-only gates + plan (fmt, tflint, validate, terraform test,
#   then terraform plan for shared/staging/prod via OIDC). Never mutates infra.
# branches.main: apply on merge in dependency order — shared (manual) -> staging
#   (auto) -> prod (manual). OIDC -> learner-atlantis-role (no boundary).
# custom.infra-oidc-smoke: kept; proves the OIDC trust chain.
#
# bootstrap is intentionally NOT here (local, run-once, LOCAL state).

image: hashicorp/terraform:1.15.6

definitions:
  caches:
    tfplugins: $HOME/.terraform.d/plugin-cache

pipelines:
  pull-requests:
    '**':
      - parallel:
          - step:
              name: lint (fmt + tflint)
              image: ghcr.io/terraform-linters/tflint:v0.52.0
              script:
                - terraform fmt -recursive -check terraform/ || (echo "Run: terraform fmt -recursive" && exit 1)
                - tflint --init
                - tflint --recursive
          - step:
              name: validate + test
              caches:
                - tfplugins
              script:
                - export TF_PLUGIN_CACHE_DIR=$HOME/.terraform.d/plugin-cache
                - mkdir -p "$TF_PLUGIN_CACHE_DIR"
                - |
                  for d in terraform/modules/network terraform/shared terraform/envs/staging terraform/envs/prod terraform/bootstrap; do
                    echo "== validate $d =="
                    terraform -chdir="$d" init -backend=false -input=false
                    terraform -chdir="$d" validate
                  done
                - |
                  for d in terraform/modules/network terraform/shared terraform/modules/ci-oidc terraform/modules/boots terraform/bootstrap; do
                    echo "== test $d =="
                    terraform -chdir="$d" init -backend=false -input=false
                    terraform -chdir="$d" test
                  done
      - step:
          name: plan (shared, staging, prod)
          oidc: true
          caches:
            - tfplugins
          script:
            - export TF_PLUGIN_CACHE_DIR=$HOME/.terraform.d/plugin-cache
            - mkdir -p "$TF_PLUGIN_CACHE_DIR"
            - echo "$BITBUCKET_STEP_OIDC_TOKEN" > /tmp/web-identity-token
            - export AWS_ROLE_ARN=arn:aws:iam::092201262369:role/learner-atlantis-role
            - export AWS_WEB_IDENTITY_TOKEN_FILE=/tmp/web-identity-token
            - export AWS_REGION=ap-southeast-3
            - |
              for d in terraform/shared terraform/envs/staging terraform/envs/prod; do
                echo "== plan $d =="
                terraform -chdir="$d" init -input=false
                terraform -chdir="$d" plan -input=false -no-color
              done

  branches:
    main:
      - step:
          name: apply-shared
          oidc: true
          trigger: manual
          deployment: shared
          script:
            - echo "$BITBUCKET_STEP_OIDC_TOKEN" > /tmp/web-identity-token
            - export AWS_ROLE_ARN=arn:aws:iam::092201262369:role/learner-atlantis-role
            - export AWS_WEB_IDENTITY_TOKEN_FILE=/tmp/web-identity-token
            - export AWS_REGION=ap-southeast-3
            - terraform -chdir=terraform/shared init -input=false
            - terraform -chdir=terraform/shared apply -input=false -no-color -auto-approve
      - step:
          name: apply-staging
          oidc: true
          deployment: staging
          script:
            - echo "$BITBUCKET_STEP_OIDC_TOKEN" > /tmp/web-identity-token
            - export AWS_ROLE_ARN=arn:aws:iam::092201262369:role/learner-atlantis-role
            - export AWS_WEB_IDENTITY_TOKEN_FILE=/tmp/web-identity-token
            - export AWS_REGION=ap-southeast-3
            - terraform -chdir=terraform/envs/staging init -input=false
            - terraform -chdir=terraform/envs/staging apply -input=false -no-color -auto-approve
      - step:
          name: apply-prod
          oidc: true
          trigger: manual
          deployment: production
          script:
            - echo "$BITBUCKET_STEP_OIDC_TOKEN" > /tmp/web-identity-token
            - export AWS_ROLE_ARN=arn:aws:iam::092201262369:role/learner-atlantis-role
            - export AWS_WEB_IDENTITY_TOKEN_FILE=/tmp/web-identity-token
            - export AWS_REGION=ap-southeast-3
            - terraform -chdir=terraform/envs/prod init -input=false
            - terraform -chdir=terraform/envs/prod apply -input=false -no-color -auto-approve

  custom:
    infra-oidc-smoke:
      - step:
          name: OIDC smoke — assume learner-atlantis-role + terraform plan
          oidc: true
          script:
            - echo "$BITBUCKET_STEP_OIDC_TOKEN" > /tmp/web-identity-token
            - export AWS_ROLE_ARN=arn:aws:iam::092201262369:role/learner-atlantis-role
            - export AWS_WEB_IDENTITY_TOKEN_FILE=/tmp/web-identity-token
            - export AWS_REGION=ap-southeast-3
            - cd terraform/shared
            - terraform init -input=false
            - terraform plan -input=false
```

- [ ] **Step 4: Verify the YAML parses**

Run: `cd /Users/dedrick/Dev/procal-infra && python3 -c "import yaml,sys; yaml.safe_load(open('bitbucket-pipelines.yml')); print('YAML OK')"`
Expected: `YAML OK` (no traceback).

- [ ] **Step 5: Commit**

```bash
cd /Users/dedrick/Dev/procal-infra
git add bitbucket-pipelines.yml
git commit -m "feat(ci): PR gates + plan, gated apply-on-main (OIDC)

pull-requests: fmt + tflint + validate + terraform test + plan (read-only).
branches.main: apply shared (manual) -> staging (auto) -> prod (manual) via
OIDC -> learner-atlantis-role. bootstrap stays local.

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 3: Confirm the `branches.main` apply block is correct

(The YAML was written whole in Task 2; this task is the reviewer gate on the apply/gating semantics.)

**Files:**
- Verify: `bitbucket-pipelines.yml` (the `pipelines.branches.main` block)

- [ ] **Step 1: Assert the gating + ordering with a parse check**

Run:
```bash
cd /Users/dedrick/Dev/procal-infra && python3 - <<'PY'
import yaml
p = yaml.safe_load(open('bitbucket-pipelines.yml'))
steps = [s['step'] for s in p['pipelines']['branches']['main']]
order = [s['name'] for s in steps]
assert order == ['apply-shared','apply-staging','apply-prod'], order
gate = {s['name']: s.get('trigger','automatic') for s in steps}
assert gate['apply-shared']=='manual' and gate['apply-prod']=='manual' and gate['apply-staging']=='automatic', gate
dep = {s['name']: s.get('deployment') for s in steps}
assert dep=={'apply-shared':'shared','apply-staging':'staging','apply-prod':'production'}, dep
assert all('apply' in ' '.join(s['script']) and 'oidc' for s in steps)
print('branches.main OK:', order, gate)
PY
```
Expected: `branches.main OK: ['apply-shared', 'apply-staging', 'apply-prod'] {'apply-shared': 'manual', 'apply-staging': 'automatic', 'apply-prod': 'manual'}`

- [ ] **Step 2: Assert PR pipeline never applies**

Run:
```bash
cd /Users/dedrick/Dev/procal-infra && python3 - <<'PY'
import yaml
p = yaml.safe_load(open('bitbucket-pipelines.yml'))
import json
pr = json.dumps(p['pipelines']['pull-requests'])
assert 'apply' not in pr, "PR pipeline must never apply!"
print('PR pipeline is plan-only: OK')
PY
```
Expected: `PR pipeline is plan-only: OK`

- [ ] **Step 3: (no commit — verification only; the file was committed in Task 2)**

If either assertion fails, fix `bitbucket-pipelines.yml` and re-commit with an amend or a `fix(ci):` commit.

---

### Task 4: Bitbucket Deployment environments (manual, repo-settings UI)

**This is a human prerequisite — no code.** The `deployment:` keys in the YAML must exist as environments in Bitbucket, or the `branches.main` pipeline fails validation.

- [ ] **Step 1: Create the three environments**

In Bitbucket → Repository settings → Pipelines → Deployments, create:
- `shared` — tier **Test**
- `staging` — tier **Staging**
- `production` — tier **Production**

- [ ] **Step 2: (recommended) Add a deployment permission/restriction to `production`**

In the `production` environment settings, restrict who can deploy (so the manual prod gate is approver-controlled). Optional but recommended.

- [ ] **Step 3: Confirm OIDC is already trusted**

No action — the existing `infra-oidc-smoke` pipeline already proves the OIDC trust to `learner-atlantis-role`. No new variables are required (config is committed; no secrets).

---

### Task 5: End-to-end verification on a real PR, then gated applies

**Files:** none (operational verification).

- [ ] **Step 1: Push a branch and open a PR**

```bash
cd /Users/dedrick/Dev/procal-infra
git checkout -b ci/pipeline
git push -u origin ci/pipeline
# open a PR ci/pipeline -> main (gh/bb UI or: open the "Create PR" link bitbucket prints)
```
Expected: Bitbucket starts the `pull-requests` pipeline for the PR.

- [ ] **Step 2: Confirm the PR pipeline is green**

In Bitbucket, watch the PR pipeline. Expected:
- `lint (fmt + tflint)` — PASS
- `validate + test` — PASS
- `plan (shared, staging, prod)` — PASS, with plan output in logs (no apply).
If `tflint` or the plan step fails, read the log, fix in a follow-up commit on `ci/pipeline`, push, and re-check. (tflint plugin install + alpine quirks are the most likely first-run snags.)

- [ ] **Step 3: Merge to `main` (this triggers the apply pipeline — coordinate with the team first)**

Merge the PR. Bitbucket runs `branches.main`:
- `apply-staging` auto-runs (expect a near-no-op; staging is already applied).
- `apply-shared` and `apply-prod` show **manual "Deploy"** buttons and DO NOT run until clicked.

- [ ] **Step 4: Verify the gates behave**

Confirm in the Bitbucket pipeline view that `apply-shared` and `apply-prod` are paused awaiting manual deploy, and `apply-staging` completed. Click **Deploy** on `apply-shared`, confirm it applies; then click `apply-prod`, confirm it applies. (Each should be a near-no-op if infra already matches.)

- [ ] **Step 5: Final sync**

```bash
cd /Users/dedrick/Dev/procal-infra
git checkout main && git pull --rebase origin main
```
Expected: local `main` == origin `main`, clean tree. Pipeline is live.

---

## Self-Review

**Spec coverage:**
- Plan-on-PR (fmt/validate/test/tflint + plan) → Task 1 (tflint), Task 2 (PR pipeline). ✓
- Gated apply on merge (staging auto; shared+prod manual), dependency order → Task 2 (YAML) + Task 3 (assertions). ✓
- OIDC → learner-atlantis-role, inlined per step → Task 2/3 YAML. ✓
- Deployment environments prerequisite → Task 4. ✓
- bootstrap excluded; Trivy excluded; keep smoke → Task 2 YAML (no bootstrap, no trivy, smoke kept). ✓
- End-to-end proof → Task 5. ✓

**Placeholder scan:** No TBD/TODO; all YAML/HCL/commands are complete and literal.

**Type/name consistency:** config dir lists are identical wherever repeated; environment names (`shared`/`staging`/`production`) match between Task 2 YAML and Task 4; OIDC role ARN identical in every step.

**Known first-run risks (call out, not blockers):** tflint plugin init on the `ghcr.io/terraform-linters/tflint` image; `terraform test` network access for provider install; env `plan` requires the `shared` remote state to exist (it does). All surface in Task 5 Step 2 and are fixable with follow-up commits on the PR branch.
