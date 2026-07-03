# CONTEXT — procal deploy model glossary

Ubiquitous language for the maps/dora app deploy model. Terms only — design
rationale lives in `docs/adr/`, operations in `docs/ansible-pipeline-runbook.md`.

## Terms

**Artifact** — an immutable build of one app, addressed by a **version id**:
`s3://group5-procal-artifacts/<app>/<version-id>.tar.gz`. Built and published
by the app repos; infra only consumes it. Never rebuilt for the same id, and
**never duplicated per environment** — one flat object serves staging and prod.

**Version id** — the opaque token that names an artifact and fills the
current-sha pointer. A git SHA or a semver (`1.4.2`) are both valid; the deploy
machinery never parses it, only matches it.

**Release** — an artifact unpacked on a host at
`/opt/procal/<app>/releases/<sha>/`. Multiple releases coexist; exactly one is
**live**.

**Live release** — the release the `/opt/procal/<app>/current` symlink points
at; the one the app's systemd unit runs.

**Current-SHA pointer** — the SSM parameter
`/group5-procal/<env>/<app>/current-sha` (holds a version id): the single
source of truth for which artifact *should* be live in an environment. Hosts
converge toward it; **they never write it**. Writers: app CI (staging pointer,
on staging tag) and the `prod-deploy` pipeline (prod pointer, via explicit
input). Nothing else.

**Promotion** — the deliberate, **per-app** act of pointing an environment's
current-sha pointer at a new version id (one promotion = one app = one id).
For prod this is an explicit `prod-deploy` pipeline input (validated against
the artifacts bucket), never an implicit side effect.

**Deploy (push)** — an operator-triggered pipeline (`staging-deploy`,
`prod-deploy`) that makes hosts converge to the pointer via Ansible over SSM.

**Boot self-deploy** — a fresh instance converging to the pointer at boot with
no Ansible involved (`procal-boot.service`). How ASG scale-ups/replacements
get their app.

**Service marker** — `/opt/procal/app` (`maps` | `dora`), written by Terraform
user-data; tells a generic-AMI instance which single app it runs.

**Generic AMI** — the one `group5-procal-app` image both prod ASGs boot: all
runtimes + deploy machinery baked, **no app code**. App code always arrives by
artifact pull.
