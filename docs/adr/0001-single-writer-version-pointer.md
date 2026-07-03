# ADR 0001 — The current-sha pointer has exactly two writers, and hosts are not among them

**Date:** 2026-07-03 · **Status:** accepted

## Context

Two competing deploy models existed. The infra repo's contract: one flat,
env-agnostic artifact (`<app>/<version-id>.tar.gz`), an SSM current-sha pointer
per env/app as the source of truth, hosts converging to it via
`pull-and-restart.sh` (pushed by Ansible, or `procal-boot` at ASG boot). The
dora app repo's pipeline: semver tags publishing **per-env artifact copies**
(`artifacts/dora/<env>/<X.Y.Z>/app.tar.gz`), deployed by its own
`deploy-dora.sh` over raw SSM send-command, never touching the pointer — which
left boot self-deploy permanently broken for dora (pointer never set, artifact
key never published), and its send-command targeting had already rotted
(lowercase `tag:service` keys no longer exist on instances).

Additionally, `pull-and-restart.sh` wrote the pointer back after every deploy,
and `prod-deploy` had no way to *change* the pointer — so promoting to prod
was an undocumented manual `aws ssm put-parameter`, and a manual one-box script
run would silently repoint the whole fleet.

## Decision

1. **The infra contract wins.** App repos keep their trunk/semver *workflow*,
   but publish one flat env-agnostic artifact (`dora/<X.Y.Z>.tar.gz`) and
   retire their own deploy transport (`deploy-dora.sh` + send-command lane).
   The pointer's value is an opaque **version id** (git SHA or semver).
2. **Exactly two pointer writers:**
   - *staging*: app CI, on the `vX.Y.Z-staging` tag (after publishing the artifact);
   - *prod*: the `prod-deploy` pipeline, from an explicit operator-supplied
     variable, validated against the artifacts bucket before writing.
3. **Hosts never write the pointer.** The `aws ssm put-parameter` write-back is
   removed from `pull-and-restart.sh`, and `ssm:PutParameter` is dropped from
   the app instance roles. A manual one-box run stays local; the next
   boot/deploy converges that box back to the pointer.

## Consequences

- Promotion is a deliberate, audited act (Bitbucket run history) with a
  validation hook; no more hand-typed `put-parameter` as the promotion path.
- Boot self-deploy works for every app because the pointer + flat artifact key
  are guaranteed by the same lane that builds the artifact.
- Build-once is enforced: staging and prod run the byte-identical object;
  promotion copies nothing.
- One-box hotfixes cannot leak fleet-wide; drift self-heals toward the pointer
  instead of self-propagating from the drifted box.
- Cost: the dora (and later maps) app pipelines must be rewritten to the
  contract, and instance-role IAM tightened to read-only on the pointer.
