---
name: docs-sync
description: Use when committing or pushing procal-infra changes that touch terraform/, ansible/, packer/, alert-agent/, or bitbucket-pipelines.yml; when a hook reminder mentions docs-sync; or when asked whether this repo's documentation matches the codebase (docs drift, stale docs, doc alignment check).
---

# docs-sync — keep procal-infra docs aligned with the code

## Overview

Docs in this repo state operational facts (which runner, which role, which
command). Code changes silently invalidate them. This skill verifies doc claims
against the code and fixes what drifted.

**Core rule: verify mapped sections claim-by-claim — never skim.** Baseline
testing showed an agent reading a 4-row table caught one stale cell and missed
the stale column next to it. When a section is in scope, check EVERY factual
claim in it (for tables: every cell) against the code before moving on.

## Doc map (which code invalidates which docs)

| Code path changed | Verify these doc sections |
| --- | --- |
| `bitbucket-pipelines.yml` | runbook: "Where the pipelines run", "Auth", "Running each pipeline"; CLAUDE.md CI mentions; CONTEXT.md "CI lane terms"; the pipeline file's own header comment |
| `ansible/**` | runbook (whole); CLAUDE.md "App deploy model"; CONTEXT.md "Deploy model terms" |
| `terraform/**` | CLAUDE.md "Repo layout", "The contract", "Network / VPN", "Hard rules"; README (matching sections) |
| `packer/**` | runbook "prod-bake"; CLAUDE.md AMI mentions |
| `alert-agent/**` | `docs/alert-agent-runbook.md` (whole); CLAUDE.md if it gains a component entry |
| anything | README "Status" / "Still OPEN" blocks — they rot fastest |

`docs/adr/*` is **append-only**: never edit an ADR to match reality; a changed
decision gets a new superseding ADR.

## Procedure

1. **Scope.** Default: `git diff origin/main...HEAD --name-only` (or staged
   files mid-commit). Deep mode (on request or quarterly): treat every doc as
   in scope.
2. **Map.** Changed paths → doc sections via the table above.
3. **Verify.** Read each mapped section. For every factual claim (runner
   labels, image names, role ARNs, file paths, "X does/doesn't exist",
   counts like "all three pipelines"), find the code that proves or refutes
   it. Cite file:line for each verdict.
4. **Fix.** Patch drifted claims in the same branch/commit. If reality is
   ambiguous or the claim looks deliberate (e.g. a design decision), report
   instead of patching and ask.
5. **Report.** End with: sections verified, claims checked, drift fixed,
   drift deferred (and why).

## Common mistakes

- Skimming a section and verifying only the claim that "looks" related — the
  adjacent cells drift together (see Core rule).
- "Fixing" an ADR — supersede, never rewrite.
- Verifying only docs the diff *edited* — the point is docs the diff *invalidated*.
- Trusting a doc's own cross-reference ("see X, which does Y") — verify Y too.
