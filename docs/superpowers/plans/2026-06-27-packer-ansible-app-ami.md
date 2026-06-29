# Packer + Ansible App-Platform AMI — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build one immutable, Packer-baked Ubuntu "app-platform" AMI (provisioned by Ansible) that maps/dora boot from; the app binary is pulled from S3 at boot, with env-specific config resolved at runtime.

**Architecture:** Ansible roles configure a throwaway instance → Packer snapshots it into a single `group5-procal-app` AMI (same image for maps+dora, staging+prod). Terraform consumes the AMI and injects only `ENV` + resource *pointers* via `user_data`; the baked `fetch-app.sh` resolves the app version from SSM, pulls the binary from `group5-procal-artifacts`, and fetches DB creds from Secrets Manager at boot. New versions roll out via ASG instance refresh.

**Tech Stack:** Packer (amazon-ebs + ansible provisioner), Ansible (no control node), Terraform (existing modules), AWS (EC2/AMI, S3, SSM Parameter Store, Secrets Manager, IAM), Bitbucket Pipelines (OIDC).

## Global Constraints

- **Account/region:** `092201262369` / `ap-southeast-3`. Local identity: `export AWS_PROFILE=092201262369_AWS-Learners-Permission`.
- **IAM hard rule:** new roles carry the `LearnerRoleBoundary-Ch1` boundary; **customer-managed policies only** (AWS-managed attach is denied). Use `modules/instance-iam`.
- **Naming:** `group5-procal-<env>-<role>-<type>`; the AMI is `group5-procal-app` (`tag:role=app`).
- **Commits:** Conventional Commits; **no `Co-Authored-By` trailer**. Run `terraform fmt -recursive` before committing TF.
- **Base OS:** Ubuntu 22.04 Jammy (Canonical owner `099720109477`) — `apt`.
- **boots is OUT of scope** (Lambda; own deploy path). This plan = maps + dora only.
- **Charter:** this reverses the v2 "no Packer/Ansible/baked AMIs" rule — `CLAUDE.md` is updated in the final task.
- **Bake identity (decided):** the AMI bake runs via OIDC → `learner-atlantis-role` (same role as Terraform); **no separate build role** — blast-radius trade-off accepted. The role can't be edited, so any missing Packer-default action is worked around on the Packer side.
- **Don't `terraform apply`/`destroy` without explicit confirmation.** Packer builds and `validate`/`test`/`plan` are safe; flag any apply.

## File Structure

```
packer/
  app.pkr.hcl                              # CREATE — amazon-ebs + ansible provisioner
  .gitignore                               # CREATE — ignore packer_cache/, manifest.json
ansible/
  ansible.cfg                              # CREATE
  .ansible-lint                            # CREATE — lint profile
  playbooks/app.yml                        # CREATE — roles: base, agents, app-runtime, app-launcher
  roles/base/{tasks,defaults}/main.yml     # CREATE
  roles/alloy/{tasks,defaults,handlers}/main.yml    # CREATE
  roles/alloy/templates/config.alloy.j2             # CREATE
  roles/app-runtime/{tasks,defaults}/main.yml       # CREATE
  roles/app-launcher/tasks/main.yml        # CREATE
  roles/app-launcher/defaults/main.yml     # CREATE
  roles/app-launcher/handlers/main.yml     # CREATE
  roles/app-launcher/templates/app.service.j2       # CREATE
  roles/app-launcher/templates/fetch-app.sh.j2      # CREATE
terraform/modules/instance/main.tf         # MODIFY — AMI selection
terraform/modules/instance/variables.tf    # MODIFY — app_ami_id, use_baked_ami
terraform/modules/instance/tests/instance.tftest.hcl   # CREATE/MODIFY — AMI selection test
terraform/modules/service-asg/main.tf      # MODIFY — same AMI selection
terraform/modules/service-asg/variables.tf # MODIFY
terraform/envs/staging/iam.tf              # MODIFY — app S3-read + SSM-read policies
terraform/envs/prod/iam.tf                 # MODIFY — same
terraform/envs/staging/compute.tf or app.tf# MODIFY — user_data env injection + SSM version param
terraform/envs/prod/...                     # MODIFY — same
bitbucket-pipelines.yml                     # MODIFY — PR gates + build-app-ami custom pipeline
docs/app-artifact-contract.md              # CREATE — the contract maps/dora repos follow
CLAUDE.md                                   # MODIFY — charter update
```

---

### Task 1: Confirm `learner-atlantis-role` can bake (GATING — do first)

**Decision:** the bake runs in CI via OIDC → **`learner-atlantis-role`** (the same role Terraform/Atlantis uses) — **no separate build role.** Accepted trade-off: the bake runs with broad infra privileges (blast radius), mitigated by keeping playbooks/Packer in-repo + gated. That role is **not locally assumable and can't be edited** (mentor-owned) — so confirm it has the bake actions, and work around anything it lacks **on the Packer side**, not by editing the role.

Baking needs `ec2:RunInstances`, `CreateImage`, `CreateSnapshot`, `CreateTags`, `RegisterImage`, `TerminateInstances`, `DescribeImages/Instances/Snapshots`, plus Packer's defaults `CreateKeyPair` + `CreateSecurityGroup` + `AuthorizeSecurityGroupIngress`.

**Files:** none (investigation).

**Interfaces:**
- Produces: confirmation that `learner-atlantis-role` can bake (or the list of missing actions + the Packer-side workaround), recorded in `docs/app-artifact-contract.md` (Task 10) and relied on by Tasks 5 + 9.

- [ ] **Step 1: Simulate the bake actions against `learner-atlantis-role`**

Run:
```bash
export AWS_PROFILE=092201262369_AWS-Learners-Permission
aws iam simulate-principal-policy \
  --policy-source-arn arn:aws:iam::092201262369:role/learner-atlantis-role \
  --action-names ec2:RunInstances ec2:CreateImage ec2:CreateSnapshot ec2:CreateTags \
  ec2:RegisterImage ec2:TerminateInstances ec2:CreateKeyPair ec2:CreateSecurityGroup \
  ec2:AuthorizeSecurityGroupIngress ec2:DescribeImages \
  --query 'EvaluationResults[].{action:EvalActionName,decision:EvalDecision}' --output table
```
Expected: a decision per action. (If `simulate-principal-policy` is itself denied on the mentor role, skip — Step 4 is the ground truth.)

- [ ] **Step 2: Plan the Packer-side workaround for any DENIED action** (the role can't be edited):
  - `CreateSecurityGroup`/`AuthorizeSecurityGroupIngress` denied → set `security_group_id` in `app.pkr.hcl` to a pre-created build SG.
  - `CreateKeyPair` denied → use an existing key (`ssh_keypair_name`) or `ssh_interface = "session_manager"` (SSM — no keypair/SG/inbound 22).
  - `RunInstances`/`CreateImage`/`CreateSnapshot` denied → **blocking** (core actions). Escalate to the mentor; record it. Without these, baking under this role is impossible.

- [ ] **Step 3: (optional) Local mechanics check under the SSO identity** — proves the Packer+Ansible template/playbook are sound, independent of the pipeline role:
```bash
cd /tmp && cat > spike.pkr.hcl <<'EOF'
packer { required_plugins { amazon = { source = "github.com/hashicorp/amazon", version = "~> 1.3" } } }
source "amazon-ebs" "spike" {
  region = "ap-southeast-3"  instance_type = "t3.micro"  ssh_username = "ubuntu"
  ami_name = "group5-procal-spike-delete-me"
  source_ami_filter { filters = { name = "ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*", root-device-type = "ebs" } owners = ["099720109477"] most_recent = true }
}
build { sources = ["source.amazon-ebs.spike"] provisioner "shell" { inline = ["echo ok"] } }
EOF
packer init spike.pkr.hcl && packer build spike.pkr.hcl
```
Expected: `finished` (✅ mechanics OK) — OR an `AccessDenied` because the **SSO identity is boundaried**; that's *expected and fine*, since the real bake runs under `learner-atlantis-role` in the pipeline. This only validates the template, not pipeline perms. Clean up:
```bash
AMI=$(aws ec2 describe-images --owners self --filters "Name=name,Values=group5-procal-spike-delete-me" --query 'Images[0].ImageId' --output text)
[ "$AMI" != "None" ] && aws ec2 deregister-image --image-id "$AMI"; rm -f /tmp/spike.pkr.hcl
```

- [ ] **Step 4: Ground truth = the first `build-app-ami` pipeline run (Task 9)** — since `learner-atlantis-role` is only reachable via OIDC in CI, its real feasibility is proven the first time the pipeline bakes. If that run fails on a missing action, apply the Step-2 Packer-side workaround (don't edit the role). No commit (no repo files changed).

---

### Task 2: Ansible scaffold + `base` role

**Files:**
- Create: `ansible/ansible.cfg`, `ansible/.ansible-lint`, `ansible/playbooks/app.yml`
- Create: `ansible/roles/base/tasks/main.yml`, `ansible/roles/base/defaults/main.yml`

**Interfaces:**
- Produces: playbook `app.yml` applying roles `[base, agents, app-runtime, app-launcher]`; the lint+syntax gate used by every later Ansible task.

- [ ] **Step 1: Create `ansible/ansible.cfg`**
```ini
[defaults]
roles_path = roles
host_key_checking = False
retry_files_enabled = False
stdout_callback = yaml
interpreter_python = auto_silent

[ssh_connection]
pipelining = True
```

- [ ] **Step 2: Create `ansible/.ansible-lint`**
```yaml
profile: production
exclude_paths:
  - .cache/
skip_list:
  - fqcn[action-core]   # allow short module names for builtins
```

- [ ] **Step 3: Create `ansible/playbooks/app.yml`**
```yaml
---
- name: Provision the procal app platform
  hosts: all
  become: true
  roles:
    - base
    - alloy
    - app-runtime
    - app-launcher
```

- [ ] **Step 4: Create `ansible/roles/base/defaults/main.yml`**
```yaml
---
base_packages:
  - curl
  - unzip
  - jq
  - ca-certificates
  - awscli
```

- [ ] **Step 5: Create `ansible/roles/base/tasks/main.yml`**
```yaml
---
- name: Update apt cache and apply safe upgrades
  ansible.builtin.apt:
    update_cache: true
    upgrade: safe
    cache_valid_time: 3600
  when: ansible_os_family == "Debian"

- name: Install common packages
  ansible.builtin.apt:
    name: "{{ base_packages }}"
    state: present
  when: ansible_os_family == "Debian"

- name: Disable SSH password authentication (SSM-only access)
  ansible.builtin.lineinfile:
    path: /etc/ssh/sshd_config
    regexp: '^#?PasswordAuthentication'
    line: 'PasswordAuthentication no'
    validate: '/usr/sbin/sshd -t -f %s'
  notify: restart sshd
  when: ansible_os_family == "Debian"
```
(The `restart sshd` handler is defined in `app-launcher` Task 4; if you prefer, add a `base/handlers/main.yml`. To keep handlers local, create `ansible/roles/base/handlers/main.yml`:)
```yaml
---
- name: restart sshd
  ansible.builtin.service:
    name: ssh
    state: restarted
```

- [ ] **Step 6: Lint + syntax-check (the test)**

Run:
```bash
cd ansible && ansible-lint playbooks/app.yml 2>&1 | tail -20
ansible-playbook --syntax-check playbooks/app.yml
```
Expected: `ansible-lint` reports the `agents`/`app-runtime`/`app-launcher` roles missing (they don't exist yet) — that's fine for now; the **base role and playbook YAML must parse with no syntax errors**. (If `ansible-lint` isn't installed: `brew install ansible-lint` or `pip install ansible-lint`.)

- [ ] **Step 7: Commit**
```bash
git add ansible/ansible.cfg ansible/.ansible-lint ansible/playbooks/app.yml ansible/roles/base/
git commit -m "feat(ansible): scaffold + base role for the app-platform image"
```

---

### Task 3: `alloy` role (Grafana Alloy → Loki/Mimir)

Ships observability to the procal **Grafana stack** (Loki for logs, Mimir for
metrics) on the shared grafana host — **not** CloudWatch. The grafana backend is
provisioned in **Spec 2**; until then Alloy installs fine and just retries its
remote-writes harmlessly.

**Files:**
- Create: `ansible/roles/alloy/tasks/main.yml`, `ansible/roles/alloy/defaults/main.yml`, `ansible/roles/alloy/handlers/main.yml`, `ansible/roles/alloy/templates/config.alloy.j2`

**Interfaces:**
- Consumes: `base` (curl, ca-certificates present).
- Produces: an enabled `alloy` service. `ENV`, `APP`, `LOKI_URL`, `MIMIR_URL` come
  from `/etc/alloy/endpoints.env` (written by Terraform `user_data`, Task 8) — NOT
  baked. Ships journald (incl. `app.service`) → Loki and host metrics → Mimir.

- [ ] **Step 1: Create `ansible/roles/alloy/defaults/main.yml`**
```yaml
---
alloy_apt_key_url: "https://apt.grafana.com/gpg.key"
alloy_apt_repo: "deb [signed-by=/etc/apt/keyrings/grafana.asc] https://apt.grafana.com stable main"
```

- [ ] **Step 2: Create `ansible/roles/alloy/handlers/main.yml`**
```yaml
---
- name: restart alloy
  ansible.builtin.systemd:
    name: alloy
    state: restarted
    daemon_reload: true
```

- [ ] **Step 3: Create `ansible/roles/alloy/templates/config.alloy.j2`** (Alloy reads endpoints from env via `sys.env`)
```alloy
loki.source.journal "app" {
  forward_to = [loki.write.default.receiver]
  labels     = { job = "app", env = sys.env("ENV"), app = sys.env("APP") }
}

loki.write "default" {
  endpoint { url = sys.env("LOKI_URL") }
}

prometheus.exporter.unix "host" { }

prometheus.scrape "host" {
  targets    = prometheus.exporter.unix.host.targets
  forward_to = [prometheus.remote_write.default.receiver]
}

prometheus.remote_write "default" {
  endpoint { url = sys.env("MIMIR_URL") }
}
```

- [ ] **Step 4: Create `ansible/roles/alloy/tasks/main.yml`**
```yaml
---
- name: Ensure apt keyrings dir
  ansible.builtin.file:
    path: /etc/apt/keyrings
    state: directory
    mode: "0755"

- name: Add the Grafana apt signing key
  ansible.builtin.get_url:
    url: "{{ alloy_apt_key_url }}"
    dest: /etc/apt/keyrings/grafana.asc
    mode: "0644"

- name: Add the Grafana apt repository
  ansible.builtin.apt_repository:
    repo: "{{ alloy_apt_repo }}"
    filename: grafana
    state: present

- name: Install Grafana Alloy
  ansible.builtin.apt:
    name: alloy
    update_cache: true
    state: present

- name: Ensure the alloy systemd drop-in dir
  ansible.builtin.file:
    path: /etc/systemd/system/alloy.service.d
    state: directory
    mode: "0755"

- name: Drop-in — load endpoints from /etc/alloy/endpoints.env
  ansible.builtin.copy:
    dest: /etc/systemd/system/alloy.service.d/endpoints.conf
    content: |
      [Service]
      EnvironmentFile=/etc/alloy/endpoints.env
    mode: "0644"
  notify: restart alloy

- name: Install the Alloy config
  ansible.builtin.template:
    src: config.alloy.j2
    dest: /etc/alloy/config.alloy
    mode: "0644"
  notify: restart alloy

- name: Enable Alloy (started at boot once endpoints.env exists)
  ansible.builtin.systemd:
    name: alloy
    enabled: true
```

- [ ] **Step 5: Lint + syntax-check**

Run:
```bash
cd ansible && ansible-lint roles/alloy 2>&1 | tail -15 && ansible-playbook --syntax-check playbooks/app.yml
```
Expected: no syntax errors; remaining lint warnings only for not-yet-created roles.

- [ ] **Step 6: Commit**
```bash
git add ansible/roles/alloy/
git commit -m "feat(ansible): alloy role — Grafana Alloy shipping to Loki/Mimir"
```

---

### Task 4: `app-runtime` + `app-launcher` roles (the heart)

**Files:**
- Create: `ansible/roles/app-runtime/tasks/main.yml`, `ansible/roles/app-runtime/defaults/main.yml`
- Create: `ansible/roles/app-launcher/{tasks,defaults,handlers}/main.yml`, `ansible/roles/app-launcher/templates/{app.service.j2,fetch-app.sh.j2}`

**Interfaces:**
- Consumes: `base` (jq, awscli, unzip present).
- Produces: a baked `app` user, `/usr/local/bin/fetch-app.sh`, and an **enabled-but-not-started** `app.service`. At boot, `fetch-app.sh` reads `/etc/app/env` (written by Terraform user_data — Task 8) for `APP`, `ENV`, `ARTIFACTS_BUCKET`, `AWS_REGION`, optional `DB_SECRET_ARN`; resolves the version from SSM `/group5-procal/${ENV}/${APP}/version`; pulls `s3://${ARTIFACTS_BUCKET}/${APP}/${VERSION}/${APP}`; writes DB creds to `/run/app/secrets.env`.

- [ ] **Step 1: Create `ansible/roles/app-runtime/defaults/main.yml`** (self-contained binary → minimal)
```yaml
---
app_runtime_packages:
  - ca-certificates
```

- [ ] **Step 2: Create `ansible/roles/app-runtime/tasks/main.yml`**
```yaml
---
- name: Install runtime dependencies for the app binary
  ansible.builtin.apt:
    name: "{{ app_runtime_packages }}"
    state: present
  when: ansible_os_family == "Debian"
```

- [ ] **Step 3: Create `ansible/roles/app-launcher/defaults/main.yml`**
```yaml
---
app_user: app
app_install_dir: /opt/app
```

- [ ] **Step 4: Create `ansible/roles/app-launcher/handlers/main.yml`**
```yaml
---
- name: reload systemd
  ansible.builtin.systemd:
    daemon_reload: true
```

- [ ] **Step 5: Create `ansible/roles/app-launcher/templates/fetch-app.sh.j2`**
```bash
#!/usr/bin/env bash
# Boot-time launcher: resolve version from SSM, pull the binary from S3, fetch DB creds.
# Reads /etc/app/env (written by Terraform user_data): APP, ENV, ARTIFACTS_BUCKET, AWS_REGION, DB_SECRET_ARN(optional)
set -euo pipefail
source /etc/app/env

VERSION="$(aws ssm get-parameter --name "/group5-procal/${ENV}/${APP}/version" \
  --region "${AWS_REGION}" --query Parameter.Value --output text)"

install -d -o {{ app_user }} -g {{ app_user }} {{ app_install_dir }}
aws s3 cp "s3://${ARTIFACTS_BUCKET}/${APP}/${VERSION}/${APP}" "{{ app_install_dir }}/${APP}" --region "${AWS_REGION}"
chmod 0755 "{{ app_install_dir }}/${APP}"
chown {{ app_user }}:{{ app_user }} "{{ app_install_dir }}/${APP}"

install -d -m 0750 -o root -g {{ app_user }} /run/app
if [ -n "${DB_SECRET_ARN:-}" ]; then
  SECRET_JSON="$(aws secretsmanager get-secret-value --secret-id "${DB_SECRET_ARN}" \
    --region "${AWS_REGION}" --query SecretString --output text)"
  umask 027
  {
    echo "DB_HOST=$(echo "$SECRET_JSON" | jq -r .host)"
    echo "DB_PORT=$(echo "$SECRET_JSON" | jq -r .port)"
    echo "DB_USER=$(echo "$SECRET_JSON" | jq -r .username)"
    echo "DB_PASS=$(echo "$SECRET_JSON" | jq -r .password)"
  } > /run/app/secrets.env
  chown root:{{ app_user }} /run/app/secrets.env
fi
```

- [ ] **Step 6: Create `ansible/roles/app-launcher/templates/app.service.j2`**
```ini
[Unit]
Description=procal app
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
EnvironmentFile=/etc/app/env
EnvironmentFile=-/run/app/secrets.env
ExecStartPre=/usr/local/bin/fetch-app.sh
ExecStart=/bin/sh -c '${APP_INSTALL_DIR:-/opt/app}/${APP}'
Restart=always
RestartSec=5
User={{ app_user }}
AmbientCapabilities=CAP_NET_BIND_SERVICE

[Install]
WantedBy=multi-user.target
```
(`fetch-app.sh` runs as root via `ExecStartPre` to write `/run/app`; the binary runs as `{{ app_user }}`. `CAP_NET_BIND_SERVICE` lets it bind :80/:443 without root if needed.)

- [ ] **Step 7: Create `ansible/roles/app-launcher/tasks/main.yml`**
```yaml
---
- name: Create the app system user
  ansible.builtin.user:
    name: "{{ app_user }}"
    system: true
    shell: /usr/sbin/nologin
    home: "{{ app_install_dir }}"
    create_home: false

- name: Create the app install dir
  ansible.builtin.file:
    path: "{{ app_install_dir }}"
    state: directory
    owner: "{{ app_user }}"
    group: "{{ app_user }}"
    mode: "0755"

- name: Install the boot launcher
  ansible.builtin.template:
    src: fetch-app.sh.j2
    dest: /usr/local/bin/fetch-app.sh
    mode: "0755"

- name: Install the systemd unit
  ansible.builtin.template:
    src: app.service.j2
    dest: /etc/systemd/system/app.service
    mode: "0644"
  notify: reload systemd

- name: Enable (do NOT start) the app service
  ansible.builtin.systemd:
    name: app.service
    enabled: true
```

- [ ] **Step 8: Full lint + syntax-check (now all roles exist)**

Run:
```bash
cd ansible && ansible-lint playbooks/app.yml 2>&1 | tail -20 && ansible-playbook --syntax-check playbooks/app.yml
```
Expected: `Passed` / no errors (warnings acceptable). Also shellcheck the rendered script logic mentally — `set -euo pipefail` present.

- [ ] **Step 9: Commit**
```bash
git add ansible/roles/app-runtime/ ansible/roles/app-launcher/
git commit -m "feat(ansible): app-runtime + app-launcher (S3 pull, SSM version, secret fetch)"
```

---

### Task 5: Packer template + pilot bake

**Files:**
- Create: `packer/app.pkr.hcl`, `packer/.gitignore`

**Interfaces:**
- Consumes: `ansible/playbooks/app.yml`; the credential path from Task 1.
- Produces: a self-owned AMI named `group5-procal-app-<git_sha>` tagged `role=app` — consumed by Task 6's Terraform data source.

- [ ] **Step 1: Create `packer/.gitignore`**
```
packer_cache/
manifest.json
```

- [ ] **Step 2: Create `packer/app.pkr.hcl`**
```hcl
packer {
  required_plugins {
    amazon  = { source = "github.com/hashicorp/amazon", version = "~> 1.3" }
    ansible = { source = "github.com/hashicorp/ansible", version = "~> 1.1" }
  }
}

variable "region"  { type = string  default = "ap-southeast-3" }
variable "git_sha" { type = string  default = "dev" }

source "amazon-ebs" "app" {
  region        = var.region
  instance_type = "t3.small"
  ssh_username  = "ubuntu"
  ami_name      = "group5-procal-app-${var.git_sha}"

  source_ami_filter {
    filters     = { name = "ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*", root-device-type = "ebs", virtualization-type = "hvm" }
    owners      = ["099720109477"]
    most_recent = true
  }

  tags          = { Name = "group5-procal-app", role = "app", built = var.git_sha, Owner = "group5" }
  snapshot_tags = { role = "app", Owner = "group5" }
}

build {
  sources = ["source.amazon-ebs.app"]
  provisioner "ansible" {
    playbook_file = "${path.root}/../ansible/playbooks/app.yml"
    user          = "ubuntu"
    use_proxy     = false
  }
}
```

- [ ] **Step 3: fmt + validate (the test)**

Run:
```bash
cd packer && packer init app.pkr.hcl && packer fmt -check app.pkr.hcl && packer validate app.pkr.hcl
```
Expected: `The configuration is valid.`

- [ ] **Step 4: Pilot bake (real AMI — requires the Task 1 credential path)**

Run (use the working identity from Task 1; if assume-role was required, export those creds first):
```bash
export AWS_PROFILE=092201262369_AWS-Learners-Permission
cd packer && packer build -var "git_sha=$(git rev-parse --short HEAD)" app.pkr.hcl
```
Expected: `Build 'amazon-ebs.app' finished` + an AMI id. Verify:
```bash
aws ec2 describe-images --owners self --filters "Name=tag:role,Values=app" \
  --query 'Images[].{id:ImageId,name:Name}' --output table
```

- [ ] **Step 5: Commit**
```bash
git add packer/
git commit -m "feat(packer): app-platform AMI template (ubuntu + ansible provisioner)"
```

---

### Task 6: Terraform — consume the baked AMI

**Files:**
- Modify: `terraform/modules/instance/variables.tf`, `terraform/modules/instance/main.tf`
- Modify: `terraform/modules/service-asg/variables.tf`, `terraform/modules/service-asg/main.tf`
- Modify: `terraform/modules/instance/tests/instance.tftest.hcl` (create if absent)

**Interfaces:**
- Consumes: the `group5-procal-app` AMI (Task 5).
- Produces: both modules select `local.ami_id` = `coalesce(var.app_ami_id, self-owned-app-ami-if-enabled, stock-ubuntu)`. New vars: `app_ami_id` (string, default null), `use_baked_ami` (bool, default false).

- [ ] **Step 1: Add variables to `terraform/modules/instance/variables.tf`**
```hcl
variable "app_ami_id" {
  type        = string
  default     = null
  description = "Explicit AMI id override. Null = resolve automatically."
}

variable "use_baked_ami" {
  type        = bool
  default     = false
  description = "When true, use the most-recent self-owned group5-procal-app AMI. False (pre-first-bake) falls back to stock Ubuntu Jammy."
}
```

- [ ] **Step 2: Modify `terraform/modules/instance/main.tf` AMI selection**

Keep the existing `data "aws_ami" "ubuntu"` block. Add the self-owned lookup + a local, and reference `local.ami_id` where `ami =` currently uses `data.aws_ami.ubuntu.id`:
```hcl
data "aws_ami" "app" {
  count       = var.app_ami_id == null && var.use_baked_ami ? 1 : 0
  most_recent = true
  owners      = ["self"]
  filter {
    name   = "tag:role"
    values = ["app"]
  }
}

locals {
  ami_id = coalesce(var.app_ami_id, try(data.aws_ami.app[0].id, null), data.aws_ami.ubuntu.id)
}
```
Then change the instance resource: `ami = local.ami_id` (was `data.aws_ami.ubuntu.id`).

- [ ] **Step 3: Apply the identical change to `service-asg`** (`variables.tf` + the launch template `image_id = local.ami_id`, same `data.aws_ami.app` + `locals` blocks).

- [ ] **Step 4: Write the failing test** — `terraform/modules/instance/tests/instance.tftest.hcl` add a run block:
```hcl
run "ami_falls_back_to_ubuntu_before_bake" {
  command = plan
  variables { use_baked_ami = false }
  assert {
    condition     = local.ami_id == data.aws_ami.ubuntu.id
    error_message = "with use_baked_ami=false and no override, must use stock Ubuntu."
  }
}

run "ami_override_wins" {
  command = plan
  variables { app_ami_id = "ami-0123456789abcdef0" }
  assert {
    condition     = local.ami_id == "ami-0123456789abcdef0"
    error_message = "app_ami_id override must win."
  }
}
```
(Use the module's existing `mock_provider "aws"` and any required variables already in its test file.)

- [ ] **Step 5: Run the test**

Run:
```bash
terraform -chdir=terraform/modules/instance init -backend=false && terraform -chdir=terraform/modules/instance test
terraform -chdir=terraform/modules/service-asg init -backend=false && terraform -chdir=terraform/modules/service-asg test
terraform fmt -recursive terraform/
```
Expected: all run blocks `pass`.

- [ ] **Step 6: Commit**
```bash
git add terraform/modules/instance/ terraform/modules/service-asg/
git commit -m "feat(tf): select baked group5-procal-app AMI with stock-ubuntu fallback"
```

---

### Task 7: Terraform — app instance IAM (S3 read + SSM read)

**Files:**
- Modify: `terraform/envs/staging/iam.tf`, `terraform/envs/prod/iam.tf`

**Interfaces:**
- Consumes: `modules/instance-iam` (existing `iam_maps`/`iam_dora` with `policy_arns`).
- Produces: per-env customer-managed policies `app_artifacts_read` (`s3:GetObject` on `arn:aws:s3:::group5-procal-artifacts/<app>/*`) and `app_ssm_read` (`ssm:GetParameter` on `/group5-procal/<env>/<app>/*`), attached to the maps/dora instance roles.

- [ ] **Step 1: Add the policies in `terraform/envs/staging/iam.tf`** (mirror in prod; `var` for env name already exists as `local.env` or similar — use the env's existing convention):
```hcl
locals { app_names = ["maps", "dora"] }

resource "aws_iam_policy" "app_artifacts_read" {
  for_each = toset(local.app_names)
  name     = "group5-procal-${local.env}-${each.key}-artifacts-read"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["s3:GetObject"]
      Resource = "arn:aws:s3:::group5-procal-artifacts/${each.key}/*"
    }]
  })
}

resource "aws_iam_policy" "app_ssm_read" {
  for_each = toset(local.app_names)
  name     = "group5-procal-${local.env}-${each.key}-ssm-read"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["ssm:GetParameter"]
      Resource = "arn:aws:ssm:ap-southeast-3:092201262369:parameter/group5-procal/${local.env}/${each.key}/*"
    }]
  })
}
```
Then add these ARNs to the relevant `module.iam_maps`/`module.iam_dora` `policy_arns` maps, e.g. `artifacts = aws_iam_policy.app_artifacts_read["maps"].arn`, `ssm_param = aws_iam_policy.app_ssm_read["maps"].arn`.

- [ ] **Step 2: Validate**

Run:
```bash
terraform -chdir=terraform/envs/staging init -backend=false && terraform -chdir=terraform/envs/staging validate
terraform -chdir=terraform/envs/prod init -backend=false && terraform -chdir=terraform/envs/prod validate
terraform fmt -recursive terraform/
```
Expected: `Success! The configuration is valid.` (Confirm `instance-iam` still applies the boundary — it does by design.)

- [ ] **Step 3: Commit**
```bash
git add terraform/envs/staging/iam.tf terraform/envs/prod/iam.tf
git commit -m "feat(tf): app instance IAM — scoped S3 artifact + SSM version read"
```

---

### Task 8: Terraform — SSM version param + user_data env injection

**Files:**
- Modify: the env compute files that instantiate `module.*_ec2` / `module.*_asg` (e.g. `terraform/envs/staging/compute.tf` + prod equivalent)

**Interfaces:**
- Consumes: `modules/instance`/`service-asg` `user_data` input; `module.secrets` secret ARNs (dora); `local.env`.
- Produces: an SSM param `/group5-procal/<env>/<app>/version` (initial `"none"`, lifecycle-ignored so the app pipeline owns it); `user_data` that writes `/etc/app/env` (`APP`, `ENV`, `ARTIFACTS_BUCKET`, `AWS_REGION`, dora-only `DB_SECRET_ARN`) **and** `/etc/alloy/endpoints.env` (`ENV`, `APP`, `LOKI_URL`, `MIMIR_URL`) for the Alloy role.

- [ ] **Step 1: Create the SSM version params**
```hcl
resource "aws_ssm_parameter" "app_version" {
  for_each = toset(local.app_names)            # ["maps","dora"]
  name     = "/group5-procal/${local.env}/${each.key}/version"
  type     = "String"
  value    = "none"                             # app pipeline overwrites this
  lifecycle { ignore_changes = [value] }
}
```

- [ ] **Step 2: Declare observability endpoint vars** (in the env `variables.tf`; refined per env once **Spec 2** provisions Loki/Mimir on the grafana host — Alloy retries harmlessly until then)
```hcl
variable "loki_url" {
  type        = string
  default     = "http://group5-procal-grafana.private.devopsinstitute.id:3100/loki/api/v1/push"
  description = "Loki push URL on the shared grafana host (provisioned in Spec 2)."
}

variable "mimir_url" {
  type        = string
  default     = "http://group5-procal-grafana.private.devopsinstitute.id:9009/api/v1/push"
  description = "Mimir remote-write URL on the shared grafana host (Spec 2)."
}
```

- [ ] **Step 3: Add the `user_data` local and pass it to the modules** (writes `/etc/app/env` for the launcher AND `/etc/alloy/endpoints.env` for Alloy — both injected, nothing baked)
```hcl
locals {
  app_user_data = {
    for app in local.app_names : app => <<-EOT
      #!/bin/bash
      install -d /etc/app /etc/alloy
      cat >/etc/app/env <<'ENVV'
      APP=${app}
      ENV=${local.env}
      ARTIFACTS_BUCKET=group5-procal-artifacts
      AWS_REGION=ap-southeast-3
      ${app == "dora" ? "DB_SECRET_ARN=${module.secrets.secret_arns["dora"]}" : ""}
      ENVV
      cat >/etc/alloy/endpoints.env <<'ALLOYV'
      ENV=${local.env}
      APP=${app}
      LOKI_URL=${var.loki_url}
      MIMIR_URL=${var.mimir_url}
      ALLOYV
      systemctl restart alloy || true
      systemctl start app.service
    EOT
  }
}
```
Set `user_data = local.app_user_data["maps"]` on the maps modules, `["dora"]` on the dora modules. Set `use_baked_ami = true` once Task 5's AMI exists (leave `false` until then so plans don't fail). (Confirm `module.secrets` exposes `secret_arns` — adjust if the output name differs.)

- [ ] **Step 4: Validate + plan-check (no apply)**

Run:
```bash
terraform -chdir=terraform/envs/staging validate && terraform fmt -recursive terraform/
```
Expected: valid. (A real `plan` needs re-provisioned shared state + creds — defer to re-provisioning; do NOT apply here.)

- [ ] **Step 5: Commit**
```bash
git add terraform/envs/staging/ terraform/envs/prod/
git commit -m "feat(tf): SSM version params + user_data env injection + alloy endpoints"
```

---

### Task 9: CI — build-app-ami pipeline + PR gates

**Files:**
- Modify: `bitbucket-pipelines.yml`

**Interfaces:**
- Consumes: the Task 1 credential path (OIDC → `learner-atlantis-role` if that's what works).
- Produces: a PR gate running `packer fmt -check`/`packer validate` + `ansible-lint`; a manual `build-app-ami` custom pipeline that bakes the AMI.

- [ ] **Step 1: Add a PR gate step** under `pipelines.pull-requests.'**'.parallel` (alpine image installing packer + ansible-lint):
```yaml
          - step:
              name: packer + ansible lint
              image: alpine:3.20
              script:
                - apk add --no-cache curl unzip python3 py3-pip
                - pip install --break-system-packages ansible-lint ansible-core
                - curl -fsSL https://releases.hashicorp.com/packer/1.11.2/packer_1.11.2_linux_amd64.zip -o /tmp/p.zip && unzip -o /tmp/p.zip -d /usr/local/bin
                - cd packer && packer fmt -check app.pkr.hcl && cd ..
                - cd ansible && ansible-lint playbooks/app.yml
```

- [ ] **Step 2: Add the `build-app-ami` custom pipeline** under `pipelines.custom`:
```yaml
    build-app-ami:
      - step:
          name: bake group5-procal-app AMI (Packer + Ansible)
          oidc: true
          image: alpine:3.20
          script:
            - apk add --no-cache curl unzip python3 py3-pip openssh-client
            - pip install --break-system-packages ansible-core
            - curl -fsSL https://releases.hashicorp.com/packer/1.11.2/packer_1.11.2_linux_amd64.zip -o /tmp/p.zip && unzip -o /tmp/p.zip -d /usr/local/bin
            - echo "$BITBUCKET_STEP_OIDC_TOKEN" > /tmp/web-identity-token
            - export AWS_ROLE_ARN=arn:aws:iam::092201262369:role/learner-atlantis-role
            - export AWS_WEB_IDENTITY_TOKEN_FILE=/tmp/web-identity-token
            - export AWS_REGION=ap-southeast-3
            - cd packer && packer init app.pkr.hcl
            - packer build -var "git_sha=${BITBUCKET_COMMIT:0:7}" app.pkr.hcl
```

- [ ] **Step 3: Validate the YAML (repo convention)**

Run:
```bash
ruby -ryaml -e 'c=YAML.load_file("bitbucket-pipelines.yml")["pipelines"]; puts "custom: "+c["custom"].keys.join(",")'
grep -nE '^[[:space:]]+- .*: ' bitbucket-pipelines.yml || echo "no colon-space trap"
```
Expected: `custom:` list includes `build-app-ami`; no colon-space matches.

- [ ] **Step 4: Commit**
```bash
git add bitbucket-pipelines.yml
git commit -m "pipeline(ci): packer/ansible PR gate + manual build-app-ami pipeline"
```

---

### Task 10: App-artifact contract doc + stub smoke test + CLAUDE.md update

**Files:**
- Create: `docs/app-artifact-contract.md`
- Modify: `CLAUDE.md`

**Interfaces:**
- Produces: the contract the (future) maps/dora repos follow; the recorded charter reversal.

- [ ] **Step 1: Create `docs/app-artifact-contract.md`** — document, verbatim: S3 layout `s3://group5-procal-artifacts/<app>/<version>/<app>` (+ optional `<app>.sha256`); the version string scheme (decide: **git short-sha**); that the app pipeline (a) uploads the binary then (b) `aws ssm put-parameter --overwrite --name /group5-procal/<env>/<app>/version --value <version>` then (c) triggers ASG instance refresh (`aws autoscaling start-instance-refresh --auto-scaling-group-name group5-procal-<env>-<app>-asg`); and that boots instead uses `aws lambda update-function-code`. Record the Task 1 build-IAM verdict.

- [ ] **Step 2: Stub smoke test of the launcher contract** (no app repo needed; needs creds + the baked AMI). Upload a stub binary + set the SSM param, then confirm a manually-launched instance from the AMI pulls + runs it:
```bash
export AWS_PROFILE=092201262369_AWS-Learners-Permission
printf '#!/bin/sh\nwhile true; do echo alive; sleep 60; done\n' > /tmp/maps && chmod +x /tmp/maps
aws s3 cp /tmp/maps s3://group5-procal-artifacts/maps/teststub/maps
aws ssm put-parameter --overwrite --name /group5-procal/staging/maps/version --value teststub --type String
```
Then (only when shared/staging is re-provisioned) launch one instance from the AMI with the Task 8 `user_data` and check `journalctl -u app.service` over SSM shows the binary running. **This step is gated on re-provisioning** — record it as the acceptance test, don't block the plan on it. Clean up the stub afterward (`aws s3 rm s3://group5-procal-artifacts/maps/teststub/maps`).

- [ ] **Step 3: Update `CLAUDE.md`** — change the "No Ansible, no Packer, no baked AMIs" line to note maps/dora now use a Packer+Ansible baked `group5-procal-app` AMI (binary pulled from S3 at boot), with a pointer to this plan + the spec; keep boots/sonar/grafana/atlantis/openvpn on their current paths.

- [ ] **Step 4: Commit**
```bash
git add docs/app-artifact-contract.md CLAUDE.md
git commit -m "docs: app-artifact contract + CLAUDE.md charter update for baked app AMI"
```

---

## Self-Review

**Spec coverage:** one image promoted (Task 6 `app_ami_id`/`use_baked_ami`, same AMI both envs) ✓; maps+dora share one AMI (one `app.pkr.hcl`, app chosen via user_data) ✓; boots excluded (Global Constraints + Task 10 contract) ✓; immutable redeploy via instance refresh (Task 10 contract + Task 8 SSM param) ✓; CaC roles base/**alloy**/app-runtime/app-launcher (Tasks 2–4) ✓; observability via **Grafana Alloy → Loki/Mimir** not CloudWatch (Task 3, endpoints injected Task 8) ✓; S3+SSM contract (Tasks 7,8,10) ✓; env-resolution chain — ENV in user_data → SSM version → S3 pull → secret fetch (Tasks 4,8) ✓; build-IAM risk (Task 1) ✓; PR gates + build pipeline (Task 9) ✓; per-env config injection (Task 8) ✓; **monorepo** (terraform/ + packer/ + ansible/ in one repo, path-scoped CI) ✓.

**Open items deferred (documented, not gaps):** real `plan`/`apply` + full E2E need shared/staging re-provisioned (Task 8/10 note); the **Loki/Mimir endpoints depend on Spec 2** (grafana host) — Alloy retries harmlessly until then; `iam_boots` Lambda-role fix is a separate spec; AMI cleanup job is later work.

**Placeholder scan:** no TBD/TODO; every code step has complete content; "same as" references are replaced by generic `for_each`/`local.app_names` patterns, not "see Task N".

**Type consistency:** `local.ami_id`, `var.app_ami_id`, `var.use_baked_ami` consistent across instance + service-asg (Task 6) and used in Task 8; SSM path `/group5-procal/<env>/<app>/version` identical in Tasks 4, 7, 8, 10; `/etc/app/env` keys (`APP`,`ENV`,`ARTIFACTS_BUCKET`,`AWS_REGION`,`DB_SECRET_ARN`) match between Task 4's `fetch-app.sh` and Task 8's user_data.

**Caveat to verify during execution:** Task 8 assumes `module.secrets` output is `secret_arns`; confirm the real output name in `terraform/modules/secrets/outputs.tf` and adjust.
