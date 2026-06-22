# Trivy Secret-Scan + modules/data Unit Test — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a Trivy secret-scan PR gate and a `terraform test` unit suite for `modules/data`, wired into the existing Bitbucket CI.

**Architecture:** Two independent additions. (1) `modules/data/tests/data.tftest.hcl` — mocked-AWS unit test asserting the encryption / managed-password toggle logic; added to the CI `test` loop. (2) A `trivy` parallel step in the `pull-requests` pipeline running `trivy fs --scanners secret`. No integration test.

**Tech Stack:** Terraform `terraform test` (mock_provider), `hashicorp/random`, Bitbucket Pipelines, Trivy (`aquasec/trivy` image).

## Global Constraints

- Work on branch **`ci/tests-trivy`** (already checked out). Do NOT push or open a PR — the controller handles that.
- **NO `Co-Authored-By` trailer** on any commit (overrides harness default).
- Conventional Commits; run `terraform fmt -recursive` before committing.
- **Never put `: ` (colon-space) in an unquoted Bitbucket script list item** — Bitbucket parses it as a map and rejects the pipeline; PyYAML does NOT catch this, so verify by grepping script items, not just `yaml.safe_load`.
- Tools run on their own per-step image (`aquasec/trivy:0.58.0`, `ghcr.io/terraform-linters/tflint:v0.52.0`); terraform steps use `hashicorp/terraform:1.15.6`.
- Do NOT modify `terraform/modules/secrets/` (access-restricted) or any module other than what each task names.
- `modules/data` has NO data sources, so `mock_provider "aws" {}` needs no `mock_data`. `random_password` (hashicorp/random) runs for real in tests — no creds.

---

### Task 1: `modules/data` unit test

**Files:**
- Create: `terraform/modules/data/tests/data.tftest.hcl`

**Interfaces:**
- Consumes (from `modules/data`): vars `name_prefix`, `subnet_ids`, `security_group_ids`, `databases`, `storage_encrypted` (default false), `manage_master_user_password` (default false); resources `aws_db_instance.this`, `random_password.this`; outputs `master_usernames`, `master_passwords`, `db_hosts`, `db_ports`.
- Produces: a test suite that joins the CI `test` loop in Task 2.

- [ ] **Step 1: Write the test file**

Create `terraform/modules/data/tests/data.tftest.hcl` with EXACTLY:

```hcl
# Unit tests for modules/data — against a fully mocked AWS provider (no creds,
# no real resources). random_password (hashicorp/random) runs for real — it's
# pure compute. Run from modules/data:
#   terraform init -backend=false && terraform test

mock_provider "aws" {}

variables {
  name_prefix        = "group5-procal-test"
  subnet_ids         = ["subnet-aaaa00000000aaaa0", "subnet-bbbb00000000bbbb0"]
  security_group_ids = ["sg-cccc00000000cccc0"]
  databases = {
    rds = {
      instance_class    = "db.t4g.micro"
      allocated_storage = 20
    }
  }
}

# Default path is KMS-free: storage unencrypted, RDS does NOT manage the
# password (the module generates one), and connection outputs are keyed by db.
run "kms_free_defaults" {
  command = apply

  assert {
    condition     = aws_db_instance.this["rds"].storage_encrypted == false
    error_message = "Default must be unencrypted storage (learner identity lacks KMS perms)."
  }
  assert {
    condition     = aws_db_instance.this["rds"].manage_master_user_password != true
    error_message = "Default must NOT let RDS manage the master password (that needs KMS)."
  }
  assert {
    condition     = aws_db_instance.this["rds"].password == random_password.this["rds"].result
    error_message = "Self-managed password must come from random_password."
  }
  assert {
    condition     = contains(keys(output.master_usernames), "rds") && contains(keys(output.db_hosts), "rds") && contains(keys(output.db_ports), "rds")
    error_message = "Outputs master_usernames/db_hosts/db_ports must be keyed by database name."
  }
}

# Managed-password mode: the toggle enables the RDS-managed secret, and the
# module must leave password null (the two ConflictWith in the provider).
run "managed_password_mode" {
  command = apply

  variables {
    manage_master_user_password = true
  }

  assert {
    condition     = aws_db_instance.this["rds"].manage_master_user_password == true
    error_message = "manage_master_user_password=true must enable the RDS-managed secret."
  }
  assert {
    condition     = aws_db_instance.this["rds"].password == null
    error_message = "When RDS manages the password, the password argument must be null."
  }
}

# Encryption is a static toggle.
run "encryption_on" {
  command = plan

  variables {
    storage_encrypted = true
  }

  assert {
    condition     = aws_db_instance.this["rds"].storage_encrypted == true
    error_message = "storage_encrypted=true must enable storage encryption."
  }
}
```

- [ ] **Step 2: Run the suite**

Run: `cd /Users/dedrick/Dev/procal-infra/terraform/modules/data && terraform init -backend=false -input=false && terraform test`
Expected: `Success! 3 passed, 0 failed.` (The module already implements this logic, so the tests pin existing behavior and should pass on the first run.)
If a run FAILS: decide whether it's a test-authoring mistake (fix the assertion — e.g. a mocked computed value behaves unexpectedly) or a genuine module regression (report it — do NOT change `modules/data/*.tf` to force a pass without flagging).

- [ ] **Step 3: fmt + commit**

```bash
cd /Users/dedrick/Dev/procal-infra
terraform fmt terraform/modules/data/tests/data.tftest.hcl
git add terraform/modules/data/tests/data.tftest.hcl
git commit -m "test(data): unit-test encryption/managed-password toggles + outputs"
```

---

### Task 2: Trivy secret-scan step + add `modules/data` to the CI test loop

**Files:**
- Modify: `bitbucket-pipelines.yml`

**Interfaces:**
- Consumes: the test suite from Task 1 (so `modules/data` passes when added to the loop).
- Produces: a `trivy secret scan` PR check + `modules/data` in the `terraform test` loop.

- [ ] **Step 1: Add the Trivy DB cache definition**

In `bitbucket-pipelines.yml`, replace:
```yaml
definitions:
  caches:
    tfplugins: $HOME/.terraform.d/plugin-cache
```
with:
```yaml
definitions:
  caches:
    tfplugins: $HOME/.terraform.d/plugin-cache
    trivy: .trivycache
```

- [ ] **Step 2: Add `modules/data` to the test loop**

Replace:
```yaml
                - |
                  for d in terraform/modules/network terraform/shared terraform/modules/ci-oidc terraform/modules/boots terraform/bootstrap; do
                    echo "== test $d =="
                    terraform -chdir="$d" init -backend=false -input=false
                    terraform -chdir="$d" test
                  done
```
with (adds `terraform/modules/data` after `terraform/shared`):
```yaml
                - |
                  for d in terraform/modules/network terraform/shared terraform/modules/data terraform/modules/ci-oidc terraform/modules/boots terraform/bootstrap; do
                    echo "== test $d =="
                    terraform -chdir="$d" init -backend=false -input=false
                    terraform -chdir="$d" test
                  done
```

- [ ] **Step 3: Add the Trivy step to the pull-requests parallel block**

Replace the existing tflint step:
```yaml
          - step:
              name: tflint
              image: ghcr.io/terraform-linters/tflint:v0.52.0
              script:
                - tflint --init
                - tflint --recursive --config "$(pwd)/.tflint.hcl"
```
with the tflint step followed by a new trivy step (both stay inside `parallel`):
```yaml
          - step:
              name: tflint
              image: ghcr.io/terraform-linters/tflint:v0.52.0
              script:
                - tflint --init
                - tflint --recursive --config "$(pwd)/.tflint.hcl"
          - step:
              name: trivy secret scan
              image: aquasec/trivy:0.58.0
              caches:
                - trivy
              script:
                - export TRIVY_CACHE_DIR=.trivycache
                - trivy fs --scanners secret --exit-code 1 --no-progress .
```

- [ ] **Step 4: Verify YAML parses AND no script item has a colon-space**

Run:
```bash
cd /Users/dedrick/Dev/procal-infra
python3 -c "import yaml; yaml.safe_load(open('bitbucket-pipelines.yml')); print('YAML OK')" 2>/dev/null || echo "(pyyaml absent — rely on the grep below)"
echo "--- script items with a colon-space (must be NONE) ---"
grep -nE '^[[:space:]]+- .*: ' bitbucket-pipelines.yml || echo "NONE"
echo "--- data is in the test loop? ---"
grep -c 'terraform/modules/data terraform/modules/ci-oidc' bitbucket-pipelines.yml
echo "--- trivy step present? ---"
grep -c 'name: trivy secret scan' bitbucket-pipelines.yml
```
Expected: `YAML OK` (or the pyyaml-absent note); colon-space check prints `NONE`; the data-in-loop count is `1`; the trivy count is `1`.

- [ ] **Step 5: Verify the Trivy secret scan passes locally (also proves no secret is committed)**

Run:
```bash
cd /Users/dedrick/Dev/procal-infra
command -v trivy >/dev/null 2>&1 || brew install trivy
trivy fs --scanners secret --exit-code 1 --no-progress .
echo "trivy exit: $?"
```
Expected: Trivy reports no secret findings and `trivy exit: 0`. (This empirically confirms the committed `*.auto.tfvars` and everything else carry no real credentials.)
If Trivy flags a FALSE positive (e.g. the `"…password…"` description string), create `.trivyignore` at repo root with the reported rule/path and a one-line justifying comment, `git add` it, and re-run until exit 0.

- [ ] **Step 6: fmt + commit**

```bash
cd /Users/dedrick/Dev/procal-infra
git add bitbucket-pipelines.yml
git status --porcelain | grep -q '.trivyignore' && git add .trivyignore
git commit -m "pipeline(ci): add Trivy secret scan + modules/data to the test loop"
```

---

## Self-Review

**Spec coverage:**
- Trivy secret-scan PR gate (secret-scanner only, pinned image, fail on findings, DB cache) → Task 2 Steps 1,3,5. ✓
- `modules/data` unit test (mocked, 3 toggle/outputs run blocks) + added to CI test loop → Task 1, Task 2 Step 2. ✓
- No integration test → nothing added. ✓
- `.trivyignore` only-if-needed → Task 2 Step 5 (conditional). ✓
- Honest limit (mocked test won't catch ConflictsWith/KMS) → encoded in the test comment + spec; not over-claimed. ✓

**Placeholder scan:** No TBD/TODO; the test HCL and YAML edits are complete and literal; the only conditional (`.trivyignore`) has explicit create-if-flagged instructions.

**Type/name consistency:** Test references `aws_db_instance.this["rds"]`, `random_password.this["rds"]`, and outputs `master_usernames`/`db_hosts`/`db_ports` — all match `modules/data` as implemented. The test-loop dir string `terraform/modules/data terraform/modules/ci-oidc` is used identically in the edit and the Step-4 grep.

**Known first-run risks (surface at PR time, not blockers):** the `aquasec/trivy:0.58.0` tag must exist (bump if it 404s); the Trivy image must have a shell for Bitbucket to run the script (alpine-based — like the tflint image, expected fine); Trivy DB download on first run (cached via `.trivycache`).
