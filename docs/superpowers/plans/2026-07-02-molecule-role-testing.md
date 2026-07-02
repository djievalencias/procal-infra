# Molecule Role-Level Testing Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Role-level Molecule tests for the `base` and `deploy` Ansible roles, running in a systemd-capable Ubuntu 22.04 Docker container, gating PRs on the Bitbucket cloud runner via Runtime v3.

**Architecture:** Role-embedded scenarios (`ansible/roles/<role>/molecule/default/`) share one base config (`ansible/.config/molecule/config.yml`) selected via the `MOLECULE_BASE_CONFIG` env var. Converge applies the role inside a privileged systemd container; the Ansible verifier asserts on the result; Molecule's built-in idempotence check runs in every `molecule test`. A new step in the `pull-requests` pipeline runs both scenarios under `runtime: cloud: version: 3` (which permits `--privileged`).

**Tech Stack:** molecule + molecule-plugins[docker], docker (python SDK), ansible-core, community.docker collection, `geerlingguy/docker-ubuntu2204-ansible` image (multi-arch — works on Apple Silicon locally and amd64 in CI).

## Global Constraints

- Spec: `docs/superpowers/specs/2026-07-02-molecule-role-testing-design.md`.
- Role-level only; hermetic — **zero AWS calls** (deploy converges with `procal_deploy` unset).
- Roles under test must keep prod behavior unchanged (testability knobs default to prod behavior).
- Commits: Conventional Commits, **no Co-Authored-By trailer**. Pull before push.
- All YAML must pass `ansible-lint` production profile (task names capitalized, FQCN module names).
- Local prereq: Docker Desktop running (`docker info` succeeds).

---

### Task 1: Local tooling + shared Molecule base config

**Files:**
- Create: `ansible/.config/molecule/config.yml`

**Interfaces:**
- Produces: the shared platform config every scenario uses, selected via `MOLECULE_BASE_CONFIG=<repo>/ansible/.config/molecule/config.yml`; a local venv at `~/.venvs/molecule` with `molecule` on PATH. Tasks 2–3 run `molecule test` from role dirs with that env var exported.

- [ ] **Step 1: Verify Docker is up**

Run: `docker info --format '{{.ServerVersion}}'`
Expected: a version string (e.g. `29.x`). If it errors, start Docker Desktop first and re-run.

- [ ] **Step 2: Create the venv with molecule + deps**

```bash
python3 -m venv ~/.venvs/molecule
source ~/.venvs/molecule/bin/activate
pip install --quiet ansible-core molecule 'molecule-plugins[docker]' docker
ansible-galaxy collection install community.docker
molecule --version
```
Expected: `molecule --version` prints a version (25.x era) with `driver: docker` available; no errors.

- [ ] **Step 3: Write the shared base config**

Create `ansible/.config/molecule/config.yml`:

```yaml
---
# Shared Molecule base config for ALL role scenarios (systemd-capable Jammy
# container — matches the prod OS). Molecule does NOT auto-discover this file
# when invoked from a role dir; export
#   MOLECULE_BASE_CONFIG=<repo>/ansible/.config/molecule/config.yml
# first (the CI molecule step does this; same for local runs).
driver:
  name: docker
platforms:
  - name: jammy-systemd
    image: geerlingguy/docker-ubuntu2204-ansible:latest
    privileged: true # required for systemd as PID 1 (allowed in CI by runtime v3)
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

- [ ] **Step 4: Commit**

```bash
git add ansible/.config/molecule/config.yml
git commit -m "test(ansible): shared Molecule base config (systemd Jammy container)"
```

---

### Task 2: `base` role scenario (+ SSM-agent testability guard)

**Files:**
- Modify: `ansible/roles/base/defaults/main.yml`
- Modify: `ansible/roles/base/tasks/main.yml` (the "Ensure SSM agent is enabled" task)
- Create: `ansible/roles/base/molecule/default/molecule.yml`
- Create: `ansible/roles/base/molecule/default/prepare.yml`
- Create: `ansible/roles/base/molecule/default/converge.yml`
- Create: `ansible/roles/base/molecule/default/verify.yml`

**Interfaces:**
- Consumes: Task 1's base config via `MOLECULE_BASE_CONFIG`; the venv.
- Produces: `base_manage_ssm_agent` (bool, default `true`) — a role default other envs may set; the scenario-layout template Tasks 3+ (and teammates) copy.

Why the two container accommodations:
- The SSM agent is a **snap** service; snapd cannot run inside Docker (no squashfs/loop devices). Guarded by a new default-`true` var — prod behavior unchanged, converge sets it `false`.
- The molecule image ships without `openssh-server` (real Ubuntu cloud images have it), so the role's sshd hardening (`lineinfile` + `sshd -t` validate) would fail on the missing file. `prepare.yml` installs it — replicating the real baseline, not weakening the test.

- [ ] **Step 1: Write the scenario files (verify first — it is the test)**

Create `ansible/roles/base/molecule/default/molecule.yml`:

```yaml
---
# Driver/platforms/verifier come from the shared base config:
# ansible/.config/molecule/config.yml (select it via MOLECULE_BASE_CONFIG).
scenario:
  name: default
```

Create `ansible/roles/base/molecule/default/prepare.yml`:

```yaml
---
- name: Prepare
  hosts: all
  become: true
  tasks:
    - name: Install openssh-server (present on real Ubuntu cloud images, absent in the molecule image)
      ansible.builtin.apt:
        name: openssh-server
        state: present
        update_cache: true
```

Create `ansible/roles/base/molecule/default/converge.yml`:

```yaml
---
- name: Converge
  hosts: all
  become: true
  vars:
    base_manage_ssm_agent: false # snap/snapd cannot run inside Docker
  roles:
    - base
```

Create `ansible/roles/base/molecule/default/verify.yml`:

```yaml
---
- name: Verify
  hosts: all
  become: true
  tasks:
    - name: Gather package facts
      ansible.builtin.package_facts:

    - name: Assert base packages are installed
      ansible.builtin.assert:
        that: item in ansible_facts.packages
        fail_msg: "expected apt package '{{ item }}' to be installed"
      loop: [curl, unzip, jq, awscli, ca-certificates]

    - name: Read sshd_config
      ansible.builtin.slurp:
        src: /etc/ssh/sshd_config
      register: base_sshd

    - name: Assert SSH hardening applied
      ansible.builtin.assert:
        that:
          - "'PasswordAuthentication no' in (base_sshd.content | b64decode)"
          - "'PermitRootLogin no' in (base_sshd.content | b64decode)"

    - name: Stat /opt/procal
      ansible.builtin.stat:
        path: /opt/procal
      register: base_opt_procal

    - name: Assert /opt/procal is a directory
      ansible.builtin.assert:
        that: base_opt_procal.stat.isdir | default(false)
```

- [ ] **Step 2: Run converge WITHOUT the guard — verify it fails (proves the guard is needed)**

```bash
source ~/.venvs/molecule/bin/activate
export MOLECULE_BASE_CONFIG="$(git rev-parse --show-toplevel)/ansible/.config/molecule/config.yml"
cd ansible/roles/base && molecule converge
```
Expected: **FAIL** on task "Ensure SSM agent is enabled" — `Could not find the requested service snap.amazon-ssm-agent.amazon-ssm-agent.service` (the converge var is set, but the role has no guard yet, so the var does nothing).

- [ ] **Step 3: Add the testability guard to the role**

In `ansible/roles/base/defaults/main.yml`, append the new default:

```yaml
---
base_packages: [curl, unzip, jq, awscli, ca-certificates]
# Manage the snap SSM agent service. Default true (prod behavior). Molecule
# sets false — snapd cannot run inside a Docker container.
base_manage_ssm_agent: true
```

In `ansible/roles/base/tasks/main.yml`, replace the SSM task:

```yaml
- name: Ensure SSM agent is enabled (snap on Ubuntu Jammy)
  ansible.builtin.systemd: { name: snap.amazon-ssm-agent.amazon-ssm-agent.service, enabled: true, state: started }
```

with:

```yaml
- name: Ensure SSM agent is enabled (snap on Ubuntu Jammy)
  ansible.builtin.systemd: { name: snap.amazon-ssm-agent.amazon-ssm-agent.service, enabled: true, state: started }
  when: base_manage_ssm_agent | bool
```

- [ ] **Step 4: Full test — verify it passes**

```bash
cd ansible/roles/base && molecule test
```
Expected: PASS through the sequence — destroy, syntax, create, prepare, converge, **idempotence** (second converge: 0 changed), **verify** (all asserts ok), destroy. Exit code 0.

- [ ] **Step 5: Lint**

```bash
cd "$(git rev-parse --show-toplevel)/ansible" && ansible-lint roles/base
```
Expected: `Passed: 0 failure(s), 0 warning(s)` at production profile.

- [ ] **Step 6: Commit**

```bash
git add ansible/roles/base
git commit -m "test(ansible): molecule scenario for the base role (+ SSM-agent guard for containers)"
```

---

### Task 3: `deploy` role scenario (hermetic — `procal_deploy` unset)

**Files:**
- Create: `ansible/roles/deploy/molecule/default/molecule.yml`
- Create: `ansible/roles/deploy/molecule/default/converge.yml`
- Create: `ansible/roles/deploy/molecule/default/verify.yml`

**Interfaces:**
- Consumes: Task 1's base config via `MOLECULE_BASE_CONFIG`; the venv. No changes to the deploy role itself.
- Produces: nothing consumed downstream (CI in Task 4 just runs it).

No `prepare.yml` needed: the role has no external deps on this path (no apt, no ssh), and with `procal_deploy` unset the AWS-calling trigger task is skipped — zero AWS.

- [ ] **Step 1: Write the scenario files**

Create `ansible/roles/deploy/molecule/default/molecule.yml`:

```yaml
---
# Driver/platforms/verifier come from the shared base config:
# ansible/.config/molecule/config.yml (select it via MOLECULE_BASE_CONFIG).
scenario:
  name: default
```

Create `ansible/roles/deploy/molecule/default/converge.yml`:

```yaml
---
- name: Converge
  hosts: all
  become: true
  vars:
    env: test
    # procal_deploy deliberately UNSET: exercises the hermetic bake/install
    # path only. The push-path trigger (restart procal-boot -> aws ssm/s3)
    # must NOT fire in a container.
  roles:
    - deploy
```

Create `ansible/roles/deploy/molecule/default/verify.yml`:

```yaml
---
- name: Verify
  hosts: all
  become: true
  tasks:
    - name: Stat pull-and-restart.sh
      ansible.builtin.stat:
        path: /opt/procal/pull-and-restart.sh
      register: deploy_script

    - name: Assert pull-and-restart.sh installed and executable
      ansible.builtin.assert:
        that:
          - deploy_script.stat.exists
          - deploy_script.stat.mode == '0755'

    - name: Stat procal-boot unit file
      ansible.builtin.stat:
        path: /etc/systemd/system/procal-boot.service
      register: deploy_unit

    - name: Assert procal-boot unit installed
      ansible.builtin.assert:
        that: deploy_unit.stat.exists

    - name: Check procal-boot is enabled
      ansible.builtin.command: systemctl is-enabled procal-boot.service
      register: deploy_enabled
      changed_when: false

    - name: Assert procal-boot enabled
      ansible.builtin.assert:
        that: deploy_enabled.stdout == 'enabled'

    - name: Check procal-boot activity (deploy trigger must have stayed off)
      ansible.builtin.command: systemctl is-active procal-boot.service
      register: deploy_active
      changed_when: false
      failed_when: false

    - name: Assert procal-boot was not started
      ansible.builtin.assert:
        that: deploy_active.stdout != 'active'
        fail_msg: "procal-boot ran during converge — the procal_deploy trigger fired in a hermetic test"

    - name: Read the env marker
      ansible.builtin.slurp:
        src: /opt/procal/env
      register: deploy_env

    - name: Assert env marker content
      ansible.builtin.assert:
        that: (deploy_env.content | b64decode | trim) == 'test'

    - name: Stat hooks dir
      ansible.builtin.stat:
        path: /opt/procal/hooks
      register: deploy_hooks

    - name: Assert hooks dir exists
      ansible.builtin.assert:
        that: deploy_hooks.stat.isdir | default(false)
```

- [ ] **Step 2: Run the full test**

```bash
source ~/.venvs/molecule/bin/activate
export MOLECULE_BASE_CONFIG="$(git rev-parse --show-toplevel)/ansible/.config/molecule/config.yml"
cd ansible/roles/deploy && molecule test
```
Expected: PASS — destroy, syntax, create, converge, idempotence (0 changed; the trigger task shows `skipping`), verify (all asserts ok), destroy. Exit 0.

- [ ] **Step 3: Lint**

```bash
cd "$(git rev-parse --show-toplevel)/ansible" && ansible-lint roles/deploy
```
Expected: `Passed: 0 failure(s), 0 warning(s)` at production profile.

- [ ] **Step 4: Commit**

```bash
git add ansible/roles/deploy/molecule
git commit -m "test(ansible): molecule scenario for the deploy role (hermetic, procal_deploy unset)"
```

---

### Task 4: CI gate — molecule step in the pull-requests pipeline (runtime v3)

**Files:**
- Modify: `bitbucket-pipelines.yml` (the `definitions:` block and the `pull-requests:` parallel gate block)

**Interfaces:**
- Consumes: Tasks 1–3's scenarios and base config (via `MOLECULE_BASE_CONFIG`).
- Produces: a blocking PR gate named `molecule (ansible role tests)`.

- [ ] **Step 1: Add a docker service memory allocation**

In `bitbucket-pipelines.yml`, the `definitions:` block currently reads:

```yaml
definitions:
  caches:
    tfplugins: $HOME/.terraform.d/plugin-cache
```

Replace it with (the systemd container + apt upgrade need more than the 1024 MB service default):

```yaml
definitions:
  caches:
    tfplugins: $HOME/.terraform.d/plugin-cache
  services:
    docker:
      memory: 3072
```

- [ ] **Step 2: Add the molecule step to the pull-requests parallel block**

In `pipelines: pull-requests: '**':`, the first item is a `- parallel:` with three steps (`fmt + validate + test`, `tflint`, `trivy (secret + misconfig)`). Append a fourth step to that same `parallel:` list:

```yaml
          - step:
              name: molecule (ansible role tests)
              # Runtime v3 permits --privileged docker run (hardened sandbox),
              # which the systemd Jammy test container requires.
              runtime:
                cloud:
                  version: 3
              image: python:3.12
              services:
                - docker
              script:
                - pip install --quiet ansible-core molecule 'molecule-plugins[docker]' docker
                - ansible-galaxy collection install community.docker
                - export MOLECULE_BASE_CONFIG="$BITBUCKET_CLONE_DIR/ansible/.config/molecule/config.yml"
                - cd ansible/roles/base && molecule test
                - cd "$BITBUCKET_CLONE_DIR/ansible/roles/deploy" && molecule test
```

- [ ] **Step 3: Validate the pipeline YAML parses**

Run: `ruby -ryaml -e 'd=YAML.load_file("bitbucket-pipelines.yml"); s=d["pipelines"]["pull-requests"]["**"][0]["parallel"]; puts "steps in parallel: #{s.length}"; puts s.map{|x| x["step"]["name"]}'`
Expected: `steps in parallel: 4` and the four step names including `molecule (ansible role tests)`.

- [ ] **Step 4: Commit and push**

```bash
git add bitbucket-pipelines.yml
git commit -m "pipeline(ci): molecule role-test gate on PRs (runtime v3, privileged systemd container)"
git pull --rebase origin main
git push origin main
```

- [ ] **Step 5: Verify the gate runs in CI**

Open the next PR (or push a trivial docs branch and open one) and confirm the `molecule (ansible role tests)` step appears in the parallel gate and goes green. If it fails on `--privileged`, confirm the step shows `runtime: cloud: version: 3` in the build log's setup section.

---

## Self-review notes

- **Spec coverage:** layout+base config (T1), base scenario (T2), deploy scenario incl. hermeticity asserts (T3), CI runtime-v3 gate (T4). Out-of-scope items from the spec have no tasks — correct.
- **Deviation from spec, justified:** two container accommodations the spec didn't enumerate — the `base_manage_ssm_agent` guard (snapd can't run in Docker) and `prepare.yml` installing `openssh-server` (absent from the molecule image, present on real cloud images). Both keep prod behavior unchanged; discovered by reading the role, documented in Task 2.
- **Type consistency:** `MOLECULE_BASE_CONFIG` path, scenario file names, and the `base_manage_ssm_agent` var name are identical across tasks.
