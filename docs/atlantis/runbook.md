# Atlantis runbook — how we ship Terraform changes

Atlantis runs `terraform plan`/`apply` **from pull-request comments**. You no longer run
`terraform apply` locally or from Bitbucket Pipelines — you open a PR, review the plan, get an
approval, and comment `atlantis apply`.

- **Atlantis UI:** `https://TODO-atlantis-hostname/` (basic-auth — creds in the team vault)
- **Projects:** `shared`, `staging`, `prod` (defined in [`atlantis.yaml`](../../atlantis.yaml)).
  `bootstrap` is **not** managed by Atlantis (local state, run by hand).

## The normal workflow (happy path)

1. **Branch + change Terraform**, push, open a PR to `main` (workspace `TODO-workspace`).
2. **Atlantis auto-plans.** Within a minute it posts a comment per affected project with the
   plan output. (First it runs the gates — fmt, validate, test, tflint, trivy — and the
   infracost cost breakdown.)
3. **Review the plan** in the PR like any code review. Check the resource adds/changes/destroys.
4. **Get an approval.** Apply is blocked until the PR is **approved** and **mergeable** (no
   conflicts) — see `apply_requirements` in `atlantis.yaml`.
5. **Apply:** comment **`atlantis apply`**. Atlantis applies all affected projects **in order**
   (shared first, then staging/prod — handled automatically by `execution_order_group`).
6. **Merge the PR** once apply succeeds and the lock releases.

> Plan is always safe (read-only). Apply changes real AWS — that's why it needs the approval.

## Comment commands (cheat-sheet)

| Comment | What it does |
|---|---|
| `atlantis plan` | Re-plan all affected projects (autoplan already does this on push) |
| `atlantis plan -p staging` | Plan just one project (`shared` / `staging` / `prod`) |
| `atlantis apply` | Apply **all** planned projects, in `execution_order_group` order |
| `atlantis apply -p shared` | Apply just one project (advanced — usually let the default ordering handle it) |
| `atlantis unlock` | Release this PR's project locks (see Locking below) |
| `atlantis help` | List commands |

## Apply ordering (shared → envs)

`shared` is `execution_order_group: 0`; `staging`/`prod` are `1`. A single `atlantis apply`
applies group 0, and only if it succeeds moves to group 1 (`abort_on_execution_order_fail`).
So **you don't need to manually apply shared first** — just `atlantis apply`. Only reach for
`-p` if you deliberately want one project.

## Locking

When a PR plans a project, Atlantis **locks** that project. If a second PR touches the same
project, its plan is blocked with a message pointing at the PR that holds the lock. To clear it:

- Merge or close the holding PR (lock releases automatically), **or**
- Comment `atlantis unlock` on the holding PR (or use the UI lock list).

**Don't unlock someone else's in-flight work** without asking — you'd let two PRs plan against
the same state.

## Troubleshooting (by symptom)

- **Plan didn't run on my PR.** The changed files probably didn't match the project's
  `autoplan.when_modified` globs. Force it: comment `atlantis plan -p <project>`. (If you edited
  a `modules/**` file, the envs should auto-plan — check the path.)
- **"Apply requirements not met."** The PR isn't approved or isn't mergeable. Get an approval /
  resolve conflicts, then re-comment `atlantis apply`.
- **A gate failed (fmt/validate/test/tflint/trivy).** The plan won't run until it passes. Read
  the failure in the PR comment / Atlantis output, fix locally, push — autoplan re-runs.
- **I pushed a fix — do I re-plan?** No need; pushing new commits **re-triggers autoplan**.
- **Plan is blocked by a lock.** Another PR holds it — see Locking.
- **Atlantis seems down / not responding to comments.** It's a single EC2 (`systemd` unit
  `atlantis.service`). Ping the box owner; recovery is `sudo systemctl restart atlantis` over
  SSM Session Manager. (With the pipeline decommissioned, Atlantis is our only path to
  plan/apply — treat outages as P1.)

## Notes

- Atlantis applies via the `learner-atlantis-role` (same identity the old pipeline used) — it
  can change the whole account. The approval gate is the control; review plans carefully.
- `bootstrap` is still applied by hand (local state) — not via Atlantis.

<!-- TODO before go-live: fill in the Atlantis hostname, Bitbucket workspace, and confirm the
     basic-auth credential location once Person 1's box is up. -->
