# Molecule role-level testing — design

**Date:** 2026-07-02 · **Owner:** Dedrick (Member A) · **Status:** approved (design)

## Goal

Role-level Molecule tests for the Ansible roles, starting with `base` and
`deploy` (Member A's lane) as the working template that Sherly (`maps`/`nginx`)
and Valencia (`dora`) replicate. Tests run in a systemd-capable Ubuntu 22.04
Docker container and gate PRs on the Bitbucket **cloud** runner via **Runtime
v3** (which allows `--privileged`).

Role-level only: no playbook/integration scenarios, no AWS calls, no
`alloy` (stub) coverage.

## Decisions (locked)

| Decision | Choice | Why |
|---|---|---|
| Driver | Docker + systemd Ubuntu 22.04 (`geerlingguy/docker-ubuntu2204-ansible`) | Roles enable systemd units and install via apt; matches prod OS (Jammy); systemctl works for real |
| Scope | `base` + `deploy` first | Establish the pattern in Member A's lane; teammates replicate for their roles |
| Deploy-role depth | Provisioning only, hermetic (`procal_deploy` unset) | Zero AWS; the push-trigger path calls aws ssm/s3 which can't run in a container without a mock harness |
| Verifier | Ansible verifier (`verify.yml` + assert) | All-Ansible shop; no pytest/testinfra dependency |
| CI | `pull-requests` step on the **cloud runner**, `runtime: cloud: version: 3`, `services: [docker]` | Runtime v3 lifted the old `--privileged` restriction, so no self-hosted runner needed; blocking gate from day one |

## Layout

```
ansible/
  .config/molecule/config.yml        # shared driver/platform/verifier boilerplate
  roles/base/molecule/default/
      molecule.yml  converge.yml  verify.yml
  roles/deploy/molecule/default/
      molecule.yml  converge.yml  verify.yml
```

- Scenarios are **role-embedded**: `cd ansible/roles/<role> && molecule test`.
  Teammates add coverage by dropping a `molecule/` dir into their role — no
  central wiring changes.
- The shared `.config/molecule/config.yml` holds the systemd-container platform
  config so per-role `molecule.yml` stays minimal. **Note:** Molecule resolves
  its base config from the *invocation* cwd, so running from a role dir must
  point at it explicitly — export `MOLECULE_BASE_CONFIG=$REPO/ansible/.config/molecule/config.yml`
  (set in the CI step; documented for local runs). Per-role `molecule.yml` then
  only carries scenario-specific bits.

## Platform (shared config)

```yaml
driver:
  name: docker
platforms:
  - name: jammy-systemd
    image: geerlingguy/docker-ubuntu2204-ansible:latest
    privileged: true
    command: /lib/systemd/systemd
    cgroupns_mode: host
    volumes:
      - /sys/fs/cgroup:/sys/fs/cgroup:rw
    tmpfs:
      - /run
      - /tmp
    pre_build_image: true
provisioner:
  name: ansible
verifier:
  name: ansible
```

Real systemd boots as PID 1, so `systemctl enable` / `is-enabled` /
`is-active` behave as on a real instance.

## `base` scenario

- **converge:** apply the `base` role.
- **verify:** all `base_packages` (curl, unzip, jq, awscli, ca-certificates)
  installed; sshd hardening lines present in `/etc/ssh/sshd_config`.
- **idempotence:** Molecule's built-in second converge must report 0 changed.

## `deploy` scenario (hermetic)

- **converge:** apply `deploy` with `env: test`; **`procal_deploy` left
  unset** → the bake/install path only. Zero AWS calls.
- **verify:**
  - `/opt/procal/pull-and-restart.sh` exists, mode `0755`
  - `procal-boot.service` unit file installed and `systemctl is-enabled` says enabled
  - `/opt/procal/env` content == `test`
  - `/opt/procal/hooks/` directory exists
  - `procal-boot.service` is **not active** (proves the deploy trigger stayed off)
- **idempotence:** built-in check.

## CI wiring (pull-requests pipeline)

```yaml
- step:
    name: molecule (base + deploy roles)
    runtime:
      cloud:
        version: 3          # allows --privileged (hardened sandbox)
    image: python:3.12
    services:
      - docker
    script:
      - pip install molecule 'molecule-plugins[docker]' docker
      - export MOLECULE_BASE_CONFIG=$BITBUCKET_CLONE_DIR/ansible/.config/molecule/config.yml
      - cd ansible/roles/base   && molecule test && cd -
      - cd ansible/roles/deploy && molecule test
```

- Runs in the existing `pull-requests` parallel gate block alongside
  fmt/tflint/trivy.
- Runtime v3 is set **per-step** so the rest of the pipeline is untouched.
- Local run needs only Docker: `cd ansible/roles/deploy && molecule test`.

## Out of scope

- AWS / pull-flow integration testing (the `procal_deploy=true` trigger, S3
  pulls, SSM parameter reads) — would need a mock `aws` harness; revisit later.
- `maps`, `nginx`, `dora` scenarios — teammates replicate the template.
- `alloy` — still a stub role.
- Playbook-level (site.yml/bake.yml) Molecule scenarios.

## Implementation notes (deviations found during execution)

- **Base config lives at the VCS root** (`.config/molecule/config.yml`), not
  `ansible/.config/`: molecule ≥ 26 auto-discovers it there from any cwd and
  **dropped the `MOLECULE_BASE_CONFIG` env var** — no flag/env needed anywhere.
- The provisioner sets `ANSIBLE_ROLES_PATH: ${MOLECULE_PROJECT_DIRECTORY}/..`
  — molecule no longer auto-adds the parent `roles/` dir.
- `base` needed a testability knob: `base_manage_ssm_agent` (default `true`;
  converge sets `false` — snapd can't run in Docker). `prepare.yml` installs
  `openssh-server` **and creates `/run/sshd`** (empty tmpfs in the container)
  so the role's `sshd -t` validation runs for real.
- The deploy scenario **caught a real role bug**: `deploy` assumed
  `/opt/procal` existed (true under site.yml/bake.yml where base runs first,
  but deploy.yml runs the role standalone). The role now creates it.
- CI also installs the `ansible.posix` collection (molecule docker plugin
  requires it alongside `community.docker`).

## Sources

- [Enable and use Runtime v3 — Atlassian Support](https://support.atlassian.com/bitbucket-cloud/docs/enable-and-use-runtime-v3/)
- [Introducing Runtime v3 — Inside Atlassian](https://www.atlassian.com/blog/bitbucket/introducing-runtime-v3-multi-arch-images-and-more-control-over-docker)

> **CI verification:** the PR gate's first green run (runtime v3 privileged
> systemd container + static docker CLI) was verified via this PR.
