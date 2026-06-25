# Atlantis setup & architecture

How Atlantis is wired into this repo, what's built so far, and the steps to take
it from "dormant infra" to "live PR-driven Terraform". For day-to-day *usage*
(PR workflow, comment commands, locking), see [`runbook.md`](runbook.md).

> **Status:** Phase 1 (AWS scaffolding) is in Terraform. Atlantis is **built but
> dormant** — it cannot yet receive webhooks (no ingress) and isn't configured.
> The existing Bitbucket Pipeline still runs infra; Atlantis runs *alongside* it
> until we deliberately cut over.

---

## What Atlantis is (one paragraph)

Atlantis is a self-hosted server that moves `terraform plan`/`apply` into the
**pull-request** workflow. Instead of engineers applying from laptops, you open a
PR, Atlantis auto-runs `plan` and posts it as a PR comment, a reviewer approves,
and someone comments `atlantis apply`. One server, one identity, one audit trail.

## The flow

```
   Developer                Bitbucket (academytools)            Atlantis EC2 (private)            AWS (092201262369)
      │                       repo: procal-infra-5                                                  ap-southeast-3
      │  1. open / push PR  ─────────▶ │                                                                  │
      │                                │  2. webhook (PR event) ───▶ │                                    │
      │                                │  via public ALB (Bitbucket   │                                    │
      │                                │  IPs only) → :4141 Atlantis  │                                    │
      │                                │                              │ 3. terraform plan                  │
      │                                │                              │    (assume learner-atlantis-role)──▶│
      │  5. plan posted as ◀───────────│ ◀── 4. plan result ──────────│                                    │
      │     PR comment                 │                              │                                    │
      │  6. review + approve ─────────▶│                              │                                    │
      │  7. comment `atlantis apply`──▶│ ───────────────────────────▶ │ 8. terraform apply ───────────────▶│
      │  9. result posted  ◀───────────│ ◀────────────────────────────│                                    │
```

The four building blocks, and where each lives in this repo:

| Block | What | Where | Status |
|---|---|---|---|
| **Server** | the `atlantis` binary on an EC2 (installed via user_data, service left stopped) | `shared/atlantis.tf` (`module.atlantis_ec2`) | ✅ built (dormant) |
| **AWS identity** | role Atlantis assumes to run TF | `shared/atlantis.tf` (`module.iam_atlantis` + assume/secret policies) | ✅ built |
| **Ingress** | public ALB (Bitbucket IPs only) → :4141 Atlantis | `shared/atlantis-alb.tf` + `modules/network` SGs | ✅ built (needs IP list set) |
| **Config** | `atlantis.yaml` + server flags + webhook + secret value | repo root / the box / Secrets Manager | ❌ not yet (Phase 3) |

---

## Why the identity is unusual (read this)

Per [`../../CLAUDE.md`](../../CLAUDE.md): `LearnerRoleBoundary-Ch1` **blocks Route 53**,
which `shared`/`edge` need. So a normal boundaried role **cannot run the estate**.
Instead, Atlantis assumes the **unboundaried, mentor-owned `learner-atlantis-role`**
(the same identity the old pipeline used).

So the Atlantis instance role is intentionally minimal: it carries the boundary
(account rule) but its only real power is **`sts:AssumeRole` → `learner-atlantis-role`**
(`aws_iam_policy.atlantis_assume`). Atlantis then assumes that role to actually
plan/apply. We do **not** edit `learner-atlantis-role` — the mentor owns it; our
account is already trusted by it.

`var.atlantis_role_arn` (set in `shared`'s tfvars) is that role's ARN.

---

## What's built (already in Terraform)

**bootstrap:**
- `aws_secretsmanager_secret.atlantis` ("group5-procal-atlantis") — **empty container**;
  the Bitbucket token + webhook secret are filled OUT-OF-BAND (never in Terraform).

**modules/network:**
- `group5-procal-atlantis-sg` — inbound 4141 from the ALB SG only; egress-all.
- `group5-procal-atlantis-alb-sg` — inbound 443 from `var.atlantis_bitbucket_ip_cidrs` only.

**shared (`atlantis.tf` + `atlantis-alb.tf`):**
- IAM: `atlantis-assume-policy` (assume the mentor `learner-atlantis-role`) +
  `atlantis-secret-read-policy` (read the bootstrap secret by name+`-*`) + the instance
  role/profile via `modules/instance-iam` (boundary + ssm + assume + secret).
- EC2: private, keyless, SSM-managed via `modules/instance`; `user_data` **installs**
  atlantis (binary + systemd unit) but leaves the service **stopped**.
- ALB: public ALB + target group (:4141, health `/healthz`) + HTTPS listener +
  ACM cert (`modules/acm-cert`, DNS-validated) + Route 53 A record + target attachment.

**Required tfvars in `shared`:**
- `atlantis_role_arn` (no default) — the mentor `learner-atlantis-role` ARN.
- `atlantis_bitbucket_ip_cidrs` (default `[]` = ALB unreachable) — Bitbucket's webhook IPs.
- `atlantis_hostname` (default `group5-procal-atlantis.devopsinstitute.id`).

---

## Activation — taking it live (Phase 3)

The infra (server, identity, ingress) is built. To actually turn Atlantis on:

1. **Fill the Bitbucket IP allowlist.** Set `atlantis_bitbucket_ip_cidrs` in
   `shared/terraform.tfvars` from Atlassian's published webhook IP ranges. Until
   set, the ALB SG has no inbound rules and Bitbucket can't reach it.
2. **Populate the secret.** Put the Bitbucket access token + webhook secret into
   the `group5-procal-atlantis` Secrets Manager secret (out-of-band — `aws secretsmanager
   put-secret-value`). Terraform only creates the empty container.
3. **Finish the systemd unit + start it** (over SSM). The user_data installed the
   binary + a placeholder unit; replace the `ExecStart` with the real server flags
   (Bitbucket base URL, `--repo-allowlist=bitbucket.org/academytools/procal-infra-5`,
   webhook secret + token from the secret via an `EnvironmentFile`, and AWS config so
   it **assumes `learner-atlantis-role`**), then `sudo systemctl enable --now atlantis`.
4. **`atlantis.yaml`** at the repo root — declare projects: `shared`, `staging`,
   `prod` (NOT `bootstrap` — local state, hand-run), with `execution_order_group`
   (shared = 0, envs = 1) and `autoplan.when_modified` globs (incl. `../modules/**`).
   The [`runbook.md`](runbook.md) already assumes this file exists.
5. **Bitbucket webhook** → `https://<atlantis_hostname>/events`, events:
   PR opened/updated/merged, with the webhook secret.

### Cut over
Verify a no-op PR plans cleanly through Atlantis, then **disable the infra
plan/apply in `bitbucket-pipelines.yml`** (keep the app deploy pipelines). At that
point the [`runbook.md`](runbook.md) workflow becomes the real process.

---

## Verifying (safe, no apply)

```sh
# bootstrap first (creates the atlantis secret container)
cd terraform/bootstrap && terraform plan
# then shared (needs atlantis_role_arn in tfvars; SGs/ALB/EC2/IAM as adds; 0 destroy)
cd terraform/shared && terraform init -backend=false && terraform test
terraform plan
```
The ALB target stays **unhealthy** until the Atlantis service is started (Phase 3) —
expected. With `atlantis_bitbucket_ip_cidrs` empty, the ALB has **no inbound** —
expected until you set it.

## Open items / TODO
- [ ] Set `atlantis_role_arn` in `shared/terraform.tfvars` (+ `.example`).
- [ ] Set `atlantis_bitbucket_ip_cidrs` (Atlassian's webhook IPs) before go-live.
- [ ] Confirm `learner-atlantis-role` already trusts our account (assumed yes).
- [ ] Populate the `group5-procal-atlantis` secret (token + webhook secret), out-of-band.
- [ ] Finish the systemd `ExecStart` + start the service; add `atlantis.yaml`; configure the webhook (Phase 3).
- [ ] Decommission the infra pipeline only after a clean Atlantis dry-run (cut over).
- [ ] Confirm the ALB health-check path matches the Atlantis version (`/healthz`).
