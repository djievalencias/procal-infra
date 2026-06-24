# Atlantis gate migration — handoff (Person 2 → Person 1)

How every check in `bitbucket-pipelines.yml` maps onto Atlantis, so Person 1 can wire the
server-side `repos.yaml` (workflows + hooks). Goal: **full migration** — Atlantis owns the
gates *and* plan/apply; the pipeline is decommissioned once parity is proven.

Hosting decided: **native Atlantis binary + systemd, no Docker.** Gate tools
(`tflint`, `trivy`, `infracost`, `terraform` 1.15.6) are installed onto the box by the
`user_data` bootstrap and must be on `PATH`. The hook scripts below are deployment-agnostic —
they just call those binaries.

## The 3 "homes" in Atlantis

| Home | Runs | Scope |
|---|---|---|
| `pre_workflow_hooks` | once per PR, **before** plan | whole repo, at repo root |
| workflow `plan`/`apply` steps | **per changed project**, in project dir | one project |
| `post_workflow_hooks` | once per PR, **after** plan | whole repo, can read plan output |

Key reason gates go in a **pre-hook**, not per-project steps: Atlantis workflows only run for
the projects a PR changed, but the pipeline checks the **whole tree** (incl. `modules/` and
`bootstrap`, which are *not* Atlantis projects). A repo-wide pre-hook preserves that coverage.

## Mapping

| Pipeline gate | Command today | Atlantis home |
|---|---|---|
| fmt | `terraform fmt -recursive -check terraform/` | pre_workflow_hook |
| validate | init `-backend=false` + `validate` over 5 roots | pre_workflow_hook |
| terraform test | init `-backend=false` + `test` over 6 dirs (mocked) | pre_workflow_hook |
| tflint | `tflint --init` + `tflint --recursive` | pre_workflow_hook |
| trivy (secret) | `trivy fs --scanners secret .` | pre_workflow_hook |
| trivy (misconfig) | `trivy config ... terraform/` | pre_workflow_hook |
| plan | per-env `terraform plan` | workflow `plan` step (Atlantis core) |
| infracost | breakdown + threshold gate | post_workflow_hook |
| apply | per-env `terraform apply` | workflow `apply` step (Atlantis core) |

Decision: **run everything on every PR** (full parity with the pipeline — simple, no
change-detection, no silent-skip risk). The gates need **no AWS creds** (fmt / validate
`-backend=false` / test mocked / tflint / trivy), so they run before Atlantis assumes
`learner-atlantis-role`. Only plan/apply/infracost use the assumed role.

## `pre_workflow_hooks` script (lifted from the pipeline)

```bash
#!/usr/bin/env bash
set -euo pipefail

# fmt — whole tree
terraform fmt -recursive -check terraform/

# validate — every root (incl. modules/network + bootstrap, which aren't Atlantis projects)
for d in terraform/modules/network terraform/shared terraform/envs/staging terraform/envs/prod terraform/bootstrap; do
  echo "== validate $d =="
  terraform -chdir="$d" init -backend=false -input=false
  terraform -chdir="$d" validate
done

# terraform test — mocked provider, no creds
for d in terraform/modules/network terraform/shared terraform/modules/data terraform/modules/ci-oidc terraform/modules/boots terraform/modules/s3 terraform/modules/service-asg terraform/modules/secrets terraform/modules/sns-sqs terraform/bootstrap; do
  echo "== test $d =="
  terraform -chdir="$d" init -backend=false -input=false
  terraform -chdir="$d" test
done

# tflint — recursive
tflint --init && tflint --recursive --config "$(pwd)/.tflint.hcl"

# trivy — secret scan (whole repo) + misconfig scan (terraform tree)
trivy fs --scanners secret --exit-code 1 .
trivy config --severity HIGH,CRITICAL --exit-code 1 --ignorefile .trivyignore terraform/
```

If any line exits non-zero, the pre-hook fails and Atlantis aborts before planning — same gate
behavior as today.

## Left for the pairing session (wire into `repos.yaml` workflows)

- **plan / apply** — Atlantis core, per project. Default workflow (`init` → `plan`; `init` →
  `apply`) is fine; apply is gated by `apply_requirements: [approved, mergeable]` (set in
  `atlantis.yaml`). These run under `AWS_PROFILE=atlantis` (assumes `learner-atlantis-role`).
- **infracost** — `post_workflow_hook` after plan; runs against the planfile and posts the cost
  breakdown + threshold gate **as a PR comment** (upgrade over today's log-only output).
  Needs `INFRACOST_API_KEY` (from SSM) and the threshold (`INFRACOST_MONTHLY_LIMIT_USD`,
  default 150). Port the awk threshold check from the pipeline as-is.

## Dependencies / flags for Person 1

- **Atlantis binary ≥ 0.37.1** — required for `--bitbucket-api-user` (Bitbucket API-token split;
  see the auth note). Pin it in the bootstrap download.
- **Gate tools on `PATH`** — `tflint` v0.52.0, `trivy` v0.71.2, `infracost` 0.10, `terraform`
  1.15.6 (match the pipeline versions).
- **Bitbucket auth** — three SSM params: `bitbucket-user` (username, git clone),
  `bitbucket-api-user` (email, API), `bitbucket-token` (scoped API token).
- **`.tflint.hcl`, `.trivyignore`, `infracost.yml`** already live in the repo root — the hooks
  reference them as-is.
