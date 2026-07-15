# CONTEXT — procal glossary

Ubiquitous language for the maps/dora app deploy model and the CI lanes. Terms
only — design rationale lives in `docs/adr/`, operations in
`docs/ansible-pipeline-runbook.md`.

## Deploy model terms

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
on every merge to main — continuous staging deployment) and the `prod-deploy`
pipeline (prod pointer, via explicit input). Nothing else.

**Auto-version** — app CI mints the version id itself on each main merge:
patch bump of the highest `vX.Y.Z` tag (`[minor]`/`[major]` commit-message
markers bump those instead), claimed atomically by pushing the git tag
*before* publishing the artifact. Tags are records minted by CI, never
triggers — the app repos have no tag lanes.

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

## CI lane terms

> **Status: the Gitea test-lane program is PARKED (2026-07).** The mirror-sync
> trigger step was removed from the app pipelines — mirrors now sync only on
> their periodic schedule, no pipeline step pokes them — deploy lanes were
> never migrated, and the team has since decided CI/CD stays on Bitbucket.
> The terms below remain the vocabulary of that dormant experiment.

**Test lane** — CI steps that produce a **verdict** on code quality (build,
unit tests, lint, molecule) and nothing else: no artifacts published, no AWS
mutated. Test lanes were the candidates for Gitea Actions (program parked).

**Deploy lane** — CI steps that publish artifacts or mutate AWS (OIDC-authed).
Deploy lanes run on Bitbucket, always — they are never migrated.

**Thin PR gate** — the one test step retained in Bitbucket's PR pipeline after
a repo's test lane moves to Gitea, so a red build still blocks merging. Exists
because Gitea runs report nothing back to Bitbucket PRs.

**Mirror-sync trigger** — the Bitbucket pipeline step that poked Gitea to pull
a repo's mirror, making CI-on-mirror event-driven; the mirror's periodic sync
interval was only a backstop. **Removed** — with the program parked, periodic
sync is the only mechanism.

**Parallel-run** — the trust-building window in which a repo's test lane runs
on both Bitbucket and Gitea. Exits only on demonstrated trigger reliability
plus verdict agreement; then the Bitbucket copy is trimmed to the thin PR gate.

**Parity first** — the parallel-run rule that a Gitea workflow replicates its
Bitbucket step exactly (same commands, no filters or optimizations), so any
divergence indicts the platform, not the workflow.

**Push-sync (plan B)** — the designated fallback if Actions and pull-mirrors
don't mix: Gitea repos become normal repos that a Bitbucket pipeline step
pushes into. Bitbucket stays the source of truth either way.
