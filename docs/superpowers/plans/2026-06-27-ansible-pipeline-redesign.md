# Ansible Roles (staging push · prod Packer) — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** One set of Ansible roles that configure + deploy maps/dora, consumed two ways — pushed via `aws_ssm` to live staging EC2, and baked by Packer into the prod ASG AMI.

**Architecture:** Roles `base/nginx/alloy/maps/dora/deploy` are connection-agnostic. Staging (stock AMI, no ALB) runs the full playbook over the `community.aws.aws_ssm` connection against an `aws_ec2` dynamic inventory; nginx fronts it with self-signed TLS (iOS ATS needs HTTPS; Let's Encrypt can't validate the private zone). Prod ASGs boot a Packer-baked platform AMI (same provision roles, no nginx); the app is pulled at boot from S3 and pushed via `aws_ssm` for fleet deploys. boots is a Lambda — out of scope.

**Tech Stack:** Ansible (collections `amazon.aws`, `community.aws`), AWS SSM (connection + agent), Packer (amazon-ebs + ansible provisioner), Bitbucket Pipelines (custom, OIDC; the Ansible push/deploy pipelines run on the **default cloud runner** since `aws_ssm` needs no VPC reachability), Terraform.

## Global Constraints

- **Account/region:** `092201262369` / `ap-southeast-3`. Pipelines: OIDC → `arn:aws:iam::092201262369:role/learner-atlantis-role`. The Ansible push/deploy pipelines run on the **default Bitbucket cloud runner** (`image: python:3.12-slim`) — the `aws_ssm` connection reaches instances via the SSM API + the instance agent, so no in-VPC runner is needed; the `procalvpc` self-hosted runner is only for steps that hit a private VPC address (e.g. SonarQube's `$SONAR_HOST_URL`).
- **Connection = `community.aws.aws_ssm`** — no SSH/keys/port 22. Hosts addressed by instance id.
- **Artifact contract:** `s3://group5-procal-artifacts/<app>/<sha>.tar.gz`; current version pointer `SSM /group5-procal/<env>/<app>/current-sha`.
- **Apps:** maps = Next.js standalone `node server.js` :5173 · dora = FastAPI `uvicorn app.main:app` :8000 `/health`, runs `alembic upgrade head` before restart. boots = Lambda (excluded).
- **nginx:** staging-only, **self-signed** TLS (LE can't validate `*.private.devopsinstitute.id`). Prod uses the ALB's ACM cert.
- **IAM hard rule:** new roles carry `LearnerRoleBoundary-Ch1`, customer-managed policies only.
- **Commits:** Conventional Commits, **no `Co-Authored-By` trailer**. `terraform fmt -recursive` before committing TF.
- Real shared infra — `lint`/`--syntax-check`/`--check`/`validate` are safe; live `aws_ssm` runs + Packer bakes are gated (run by owner A via the pipeline).

## Task ownership (3 members)

| Member | Tasks | Theme |
|---|---|---|
| **A — Dedrick** | 1, 2, 7, 8, 9, 10, 11 | scaffold + deploy framework + 3 pipelines + Packer + Terraform glue + docs (integrator) |
| **B — Sherly** | 4, 5, 6 | maps role + nginx (front door) + alloy (observability) |
| **C — Valencia** | 3 | dora role + alembic deploy hook + dora env/secret contract |

A pushes Tasks 1–2 first (scaffold + deploy framework + the contract) to unblock B and C. One branch per task; each owns separate role dirs.

## File Structure

```
ansible/
  ansible.cfg · .ansible-lint · requirements.yml
  inventory/aws_ec2.yml            # dynamic inventory (aws_ec2 plugin)
  group_vars/all.yml               # shared vars (artifacts bucket, region, app ports)
  playbooks/site.yml               # full provision + deploy (staging)
  playbooks/deploy.yml             # deploy role only (prod fleet push)
  playbooks/bake.yml               # provision roles only (prod Packer; no nginx/deploy)
  roles/{base,nginx,alloy,maps,dora,deploy}/**
packer/app.pkr.hcl                 # prod bake — runs playbooks/bake.yml local
bitbucket-pipelines.yml            # + custom: staging-deploy, prod-bake, prod-deploy
terraform/...                      # instance tags service/env; aws_ssm IAM + SSM params; prod launch-template AMI
docs/ansible-pipeline-runbook.md
```

---

### Task 1 — Ansible scaffold + dynamic inventory + base role  (Owner: A)

**Files:** `ansible/ansible.cfg`, `.ansible-lint`, `requirements.yml`, `inventory/aws_ec2.yml`, `group_vars/all.yml`, `playbooks/site.yml`, `playbooks/deploy.yml`, `playbooks/bake.yml`, `roles/base/{tasks,defaults}/main.yml`.

**Interfaces:**
- Produces: the project skeleton; `base` guarantees `curl unzip jq awscli ca-certificates` + a running SSM agent + `/opt/procal`; the three playbooks + the inventory every later task builds on.

- [ ] **Step 1: `ansible/requirements.yml`**
```yaml
---
collections:
  - name: amazon.aws
    version: ">=8.0.0"
  - name: community.aws
    version: ">=8.0.0"
```

- [ ] **Step 2: `ansible/ansible.cfg`**
```ini
[defaults]
roles_path = roles
inventory = inventory/aws_ec2.yml
host_key_checking = False
stdout_callback = yaml
interpreter_python = auto_silent
[inventory]
enable_plugins = amazon.aws.aws_ec2
```

- [ ] **Step 3: `ansible/inventory/aws_ec2.yml`** (discover hosts by tag; group by service/env)
```yaml
---
plugin: amazon.aws.aws_ec2
regions: [ap-southeast-3]
filters:
  tag:project: procal
  instance-state-name: [running]
keyed_groups:
  - key: tags.service
    prefix: svc
  - key: tags.env
    prefix: env
hostnames:
  - instance-id
compose:
  ansible_aws_ssm_instance_id: instance_id
```

- [ ] **Step 4: `ansible/group_vars/all.yml`**
```yaml
---
ansible_connection: community.aws.aws_ssm
ansible_aws_ssm_region: ap-southeast-3
ansible_aws_ssm_bucket_name: group5-procal-artifacts
ansible_aws_ssm_s3_addressing_style: virtual
artifacts_bucket: group5-procal-artifacts
app_ports: { maps: 5173, dora: 8000 }
```

- [ ] **Step 5: `ansible/playbooks/site.yml`** (full provision + deploy — staging push)
```yaml
---
- name: Provision + deploy procal apps
  hosts: all
  become: true
  roles:
    - base
    - { role: nginx, when: env == "staging" }
    - alloy
    - { role: maps, when: "'maps' in (service | default(''))" }
    - { role: dora, when: "'dora' in (service | default(''))" }
    - deploy
  vars:
    env: "{{ tags.env | default('staging') }}"
    service: "{{ tags.service | default('') }}"
```

- [ ] **Step 6: `ansible/playbooks/deploy.yml`** (deploy role only — prod fleet push)
```yaml
---
- name: Deploy procal app
  hosts: all
  become: true
  roles: [deploy]
  vars:
    env: "{{ tags.env }}"
    service: "{{ tags.service }}"
```

- [ ] **Step 7: `ansible/playbooks/bake.yml`** (provision roles only — prod Packer; no nginx, no deploy)
```yaml
---
- name: Bake the procal app platform
  hosts: all
  become: true
  roles: [base, alloy, maps, dora]
```

- [ ] **Step 8: `roles/base/defaults/main.yml`**
```yaml
---
base_packages: [curl, unzip, jq, awscli, ca-certificates]
```

- [ ] **Step 9: `roles/base/tasks/main.yml`**
```yaml
---
- name: Update apt cache + safe upgrade
  ansible.builtin.apt: { update_cache: true, upgrade: safe, cache_valid_time: 3600 }

- name: Install common packages
  ansible.builtin.apt: { name: "{{ base_packages }}", state: present }

- name: Ensure SSM agent is enabled (snap on Ubuntu Jammy)
  ansible.builtin.systemd: { name: snap.amazon-ssm-agent.amazon-ssm-agent.service, enabled: true, state: started }

- name: Create /opt/procal
  ansible.builtin.file: { path: /opt/procal, state: directory, mode: "0755" }
```

- [ ] **Step 10: Install collections + lint + syntax-check**

Run:
```bash
cd ansible && ansible-galaxy collection install -r requirements.yml
ansible-lint roles/base 2>&1 | tail -15
ansible-playbook --syntax-check playbooks/site.yml playbooks/deploy.yml playbooks/bake.yml
```
Expected: no syntax errors (lint warnings for not-yet-created roles are fine). Create `ansible/.ansible-lint` with `profile: production` + `skip_list: [fqcn[action-core]]` if lint is noisy.

- [ ] **Step 11: Commit**
```bash
git add ansible/ansible.cfg ansible/.ansible-lint ansible/requirements.yml ansible/inventory ansible/group_vars ansible/playbooks ansible/roles/base
git commit -m "feat(ansible): scaffold, aws_ec2 inventory, aws_ssm connection, base role"
```

---

### Task 2 — `deploy` role (pull/migrate/restart + current-sha) + boot oneshot  (Owner: A)

**Files:** `roles/deploy/{tasks,defaults}/main.yml`, `roles/deploy/templates/procal-boot.service.j2`, `roles/deploy/files/pull-and-restart.sh`.

**Interfaces:**
- Consumes: `base`; the per-app `<app>.service` units (Tasks 3/4); the artifact + SSM contract.
- Produces: `/opt/procal/pull-and-restart.sh <app> <sha>` (download tarball → `releases/<sha>` → run `/opt/procal/hooks/<app>.sh` if present → flip `current` symlink → write SSM `current-sha` → restart `<app>.service`); a `procal-boot.service` oneshot that reads `current-sha` from SSM and self-deploys (prod ASG scale-out).

- [ ] **Step 1: `roles/deploy/files/pull-and-restart.sh`** (baked verbatim)
```bash
#!/usr/bin/env bash
set -euo pipefail
APP="$1"; SHA="$2"; REGION=ap-southeast-3; BUCKET=group5-procal-artifacts
ENV="$(cat /opt/procal/env 2>/dev/null || echo unknown)"
REL="/opt/procal/${APP}/releases/${SHA}"
install -d "$REL"
aws s3 cp "s3://${BUCKET}/${APP}/${SHA}.tar.gz" "/tmp/${APP}-${SHA}.tgz" --region "$REGION"
tar xzf "/tmp/${APP}-${SHA}.tgz" -C "$REL"
[ -x "/opt/procal/hooks/${APP}.sh" ] && "/opt/procal/hooks/${APP}.sh" "$REL"
ln -sfn "$REL" "/opt/procal/${APP}/current"
aws ssm put-parameter --overwrite --name "/group5-procal/${ENV}/${APP}/current-sha" \
  --value "$SHA" --type String --region "$REGION" || true
systemctl restart "${APP}.service"
```

- [ ] **Step 2: `roles/deploy/templates/procal-boot.service.j2`** (self-deploy on fresh ASG instance)
```ini
[Unit]
Description=procal boot self-deploy
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/bin/bash -c 'APP="{{ deploy_app }}"; ENV="$(cat /opt/procal/env)"; SHA="$(aws ssm get-parameter --name /group5-procal/$ENV/$APP/current-sha --region ap-southeast-3 --query Parameter.Value --output text)"; [ "$SHA" != "None" ] && /opt/procal/pull-and-restart.sh "$APP" "$SHA"'

[Install]
WantedBy=multi-user.target
```

- [ ] **Step 3: `roles/deploy/defaults/main.yml`**
```yaml
---
deploy_app: "{{ service }}"
```

- [ ] **Step 4: `roles/deploy/tasks/main.yml`**
```yaml
---
- name: Install pull-and-restart.sh
  ansible.builtin.copy: { src: pull-and-restart.sh, dest: /opt/procal/pull-and-restart.sh, mode: "0755" }

- name: Create hooks dir
  ansible.builtin.file: { path: /opt/procal/hooks, state: directory, mode: "0755" }

- name: Record env marker
  ansible.builtin.copy: { content: "{{ env }}", dest: /opt/procal/env, mode: "0644" }

- name: Install boot self-deploy unit
  ansible.builtin.template: { src: procal-boot.service.j2, dest: /etc/systemd/system/procal-boot.service, mode: "0644" }

- name: Enable boot self-deploy
  ansible.builtin.systemd: { name: procal-boot.service, enabled: true, daemon_reload: true }
```

- [ ] **Step 5: lint + shellcheck + commit**
```bash
cd ansible && ansible-lint roles/deploy && shellcheck roles/deploy/files/pull-and-restart.sh
git add ansible/roles/deploy && git commit -m "feat(ansible): deploy role — pull-and-restart + boot self-deploy + current-sha"
```

---

### Task 3 — `dora` role (Python 3.12 + uvicorn unit + alembic hook)  (Owner: C)

**Files:** `roles/dora/{tasks,defaults}/main.yml`, `roles/dora/templates/dora.service.j2`, `roles/dora/files/hooks/dora.sh`.

**Interfaces:**
- Consumes: `base` (jq/awscli); the release layout `/opt/procal/dora/current` + the `/opt/procal/hooks/<app>.sh` convention from Task 2.
- Produces: Python 3.12 installed; `dora.service` (uvicorn :8000, `EnvironmentFile=/etc/procal/dora.env`); the `dora.sh` deploy hook running `alembic upgrade head`.

- [ ] **Step 1: `roles/dora/tasks/main.yml`**
```yaml
---
- name: Add deadsnakes PPA (Python 3.12 on Jammy)
  ansible.builtin.apt_repository: { repo: "ppa:deadsnakes/ppa", state: present }

- name: Install Python 3.12
  ansible.builtin.apt: { name: [python3.12, python3.12-venv], update_cache: true, state: present }

- name: Create /etc/procal env dir
  ansible.builtin.file: { path: /etc/procal, state: directory, mode: "0755" }

- name: Install the dora deploy hook
  ansible.builtin.copy: { src: hooks/dora.sh, dest: /opt/procal/hooks/dora.sh, mode: "0755" }

- name: Install dora.service
  ansible.builtin.template: { src: dora.service.j2, dest: /etc/systemd/system/dora.service, mode: "0644" }

- name: Enable (don't start) dora.service
  ansible.builtin.systemd: { name: dora.service, enabled: true, daemon_reload: true }
```

- [ ] **Step 2: `roles/dora/templates/dora.service.j2`**
```ini
[Unit]
Description=procal dora (FastAPI)
After=network-online.target
Wants=network-online.target

[Service]
WorkingDirectory=/opt/procal/dora/current
EnvironmentFile=/etc/procal/dora.env
Environment=PYTHONPATH=/opt/procal/dora/current/vendor
ExecStart=/usr/bin/python3.12 -m uvicorn app.main:app --host 0.0.0.0 --port 8000
Restart=always
RestartSec=5
User=root

[Install]
WantedBy=multi-user.target
```

- [ ] **Step 3: `roles/dora/files/hooks/dora.sh`** (schema-first; runs before restart)
```bash
#!/usr/bin/env bash
set -euo pipefail
REL="$1"
cd "$REL"
set -a; [ -f /etc/procal/dora.env ] && . /etc/procal/dora.env; set +a
PYTHONPATH="$REL/vendor" /usr/bin/python3.12 -m alembic upgrade head
```

- [ ] **Step 4: lint + shellcheck + commit**
```bash
cd ansible && ansible-lint roles/dora && shellcheck roles/dora/files/hooks/dora.sh
git add ansible/roles/dora && git commit -m "feat(ansible): dora role — python 3.12, uvicorn unit, alembic deploy hook"
```

- [ ] **Step 5: Hand the dora env-key list to Terraform** — confirm `/etc/procal/dora.env` keys from `~/Dev/dora-learner-5/.env.example` (`APP_ENV, MAPS_URL, RDS_HOST, RDS_SECRET_ARN, DB_SSL_CA, AWS_REGION, JWT_ALGORITHM, JWT_EXPIRE_MINUTES, SQS_QUEUE_URL, SNS_TOPIC_ARN, OUTBOX_POLL_INTERVAL`) and give them to whoever writes Task 10's user_data/SSM injection. (No commit — coordination.)

---

### Task 4 — `maps` role (Node 20 + Next.js unit)  (Owner: B)

**Files:** `roles/maps/{tasks,defaults}/main.yml`, `roles/maps/templates/maps.service.j2`.

**Interfaces:**
- Consumes: `base`; release layout `/opt/procal/maps/current`.
- Produces: Node 20 installed; `maps.service` running `node server.js` on :5173, `EnvironmentFile=/etc/procal/maps.env`.

- [ ] **Step 1: `roles/maps/tasks/main.yml`**
```yaml
---
- name: Add NodeSource key
  ansible.builtin.get_url: { url: "https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key", dest: /etc/apt/keyrings/nodesource.asc, mode: "0644" }

- name: Add NodeSource repo (Node 20)
  ansible.builtin.apt_repository:
    repo: "deb [signed-by=/etc/apt/keyrings/nodesource.asc] https://deb.nodesource.com/node_20.x nodistro main"
    filename: nodesource
    state: present

- name: Install Node 20
  ansible.builtin.apt: { name: nodejs, update_cache: true, state: present }

- name: Create /etc/procal env dir
  ansible.builtin.file: { path: /etc/procal, state: directory, mode: "0755" }

- name: Install maps.service
  ansible.builtin.template: { src: maps.service.j2, dest: /etc/systemd/system/maps.service, mode: "0644" }

- name: Enable (don't start) maps.service
  ansible.builtin.systemd: { name: maps.service, enabled: true, daemon_reload: true }
```

- [ ] **Step 2: `roles/maps/templates/maps.service.j2`**
```ini
[Unit]
Description=procal maps (Next.js)
After=network-online.target
Wants=network-online.target

[Service]
WorkingDirectory=/opt/procal/maps/current
EnvironmentFile=-/etc/procal/maps.env
Environment=PORT=5173 HOSTNAME=0.0.0.0
ExecStart=/usr/bin/node /opt/procal/maps/current/server.js
Restart=always
RestartSec=5
User=root

[Install]
WantedBy=multi-user.target
```

- [ ] **Step 3: lint + commit**
```bash
cd ansible && ansible-lint roles/maps
git add ansible/roles/maps && git commit -m "feat(ansible): maps role — node 20 + next.js standalone unit"
```

---

### Task 5 — `nginx` role (staging TLS reverse proxy, self-signed)  (Owner: B)

**Files:** `roles/nginx/{tasks,defaults}/main.yml`, `roles/nginx/templates/{procal.conf.j2}`, `roles/nginx/handlers/main.yml`.

**Interfaces:**
- Consumes: `base`; `app_ports` from `group_vars/all.yml`; the host's `service` (maps→5173, dora→8000).
- Produces: nginx on :443 with a self-signed cert proxying to the local app port. Applied **only when `env == "staging"`** (gated in `site.yml`).

- [ ] **Step 1: `roles/nginx/defaults/main.yml`**
```yaml
---
nginx_server_name: "{{ service }}-staging.private.devopsinstitute.id"
nginx_cert_dir: /etc/nginx/tls
```

- [ ] **Step 2: `roles/nginx/handlers/main.yml`**
```yaml
---
- name: reload nginx
  ansible.builtin.systemd: { name: nginx, state: reloaded }
```

- [ ] **Step 3: `roles/nginx/templates/procal.conf.j2`**
```nginx
server {
    listen 443 ssl;
    server_name {{ nginx_server_name }};
    ssl_certificate     {{ nginx_cert_dir }}/server.crt;
    ssl_certificate_key {{ nginx_cert_dir }}/server.key;
    location / {
        proxy_pass http://127.0.0.1:{{ app_ports[service] }};
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
    }
}
```

- [ ] **Step 4: `roles/nginx/tasks/main.yml`**
```yaml
---
- name: Install nginx + openssl
  ansible.builtin.apt: { name: [nginx, openssl], update_cache: true, state: present }

- name: Cert dir
  ansible.builtin.file: { path: "{{ nginx_cert_dir }}", state: directory, mode: "0700" }

- name: Generate a self-signed cert (iOS app must trust it / add an ATS exception)
  ansible.builtin.command:
    cmd: >
      openssl req -x509 -nodes -days 825 -newkey rsa:2048
      -keyout {{ nginx_cert_dir }}/server.key -out {{ nginx_cert_dir }}/server.crt
      -subj "/CN={{ nginx_server_name }}"
      -addext "subjectAltName=DNS:{{ nginx_server_name }}"
    creates: "{{ nginx_cert_dir }}/server.crt"

- name: Install the procal site
  ansible.builtin.template: { src: procal.conf.j2, dest: /etc/nginx/sites-available/procal.conf, mode: "0644" }
  notify: reload nginx

- name: Enable the site + drop the default
  ansible.builtin.file: { src: /etc/nginx/sites-available/procal.conf, dest: /etc/nginx/sites-enabled/procal.conf, state: link }
  notify: reload nginx

- name: Remove default site
  ansible.builtin.file: { path: /etc/nginx/sites-enabled/default, state: absent }
  notify: reload nginx

- name: Enable nginx
  ansible.builtin.systemd: { name: nginx, enabled: true, state: started }
```

- [ ] **Step 5: lint + nginx config test (if nginx available locally) + commit**
```bash
cd ansible && ansible-lint roles/nginx
git add ansible/roles/nginx && git commit -m "feat(ansible): nginx role — staging self-signed TLS reverse proxy"
```

---

### Task 6 — `alloy` role (Grafana Alloy → Loki/Mimir)  (Owner: B)

**Files:** `roles/alloy/{tasks,defaults,handlers}/main.yml`, `roles/alloy/templates/config.alloy.j2`.

**Interfaces:**
- Consumes: `base`; `/etc/alloy/endpoints.env` (written by Terraform user_data, Task 10).
- Produces: Alloy enabled, shipping journald → Loki + host metrics → Mimir; endpoints from env via `sys.env()`.

- [ ] **Step 1: `roles/alloy/defaults/main.yml`**
```yaml
---
alloy_apt_key_url: "https://apt.grafana.com/gpg.key"
alloy_apt_repo: "deb [signed-by=/etc/apt/keyrings/grafana.asc] https://apt.grafana.com stable main"
```

- [ ] **Step 2: `roles/alloy/handlers/main.yml`**
```yaml
---
- name: restart alloy
  ansible.builtin.systemd: { name: alloy, state: restarted, daemon_reload: true }
```

- [ ] **Step 3: `roles/alloy/templates/config.alloy.j2`**
```alloy
loki.source.journal "app" {
  forward_to = [loki.write.default.receiver]
  labels     = { job = "app", env = sys.env("ENV"), app = sys.env("APP") }
}
loki.write "default" { endpoint { url = sys.env("LOKI_URL") } }
prometheus.exporter.unix "host" { }
prometheus.scrape "host" {
  targets    = prometheus.exporter.unix.host.targets
  forward_to = [prometheus.remote_write.default.receiver]
}
prometheus.remote_write "default" { endpoint { url = sys.env("MIMIR_URL") } }
```

- [ ] **Step 4: `roles/alloy/tasks/main.yml`**
```yaml
---
- name: Keyrings dir
  ansible.builtin.file: { path: /etc/apt/keyrings, state: directory, mode: "0755" }
- name: Grafana apt key
  ansible.builtin.get_url: { url: "{{ alloy_apt_key_url }}", dest: /etc/apt/keyrings/grafana.asc, mode: "0644" }
- name: Grafana apt repo
  ansible.builtin.apt_repository: { repo: "{{ alloy_apt_repo }}", filename: grafana, state: present }
- name: Install Alloy
  ansible.builtin.apt: { name: alloy, update_cache: true, state: present }
- name: Drop-in for endpoints.env
  ansible.builtin.copy:
    dest: /etc/systemd/system/alloy.service.d/endpoints.conf
    content: "[Service]\nEnvironmentFile=/etc/alloy/endpoints.env\n"
    mode: "0644"
  notify: restart alloy
- name: Alloy config
  ansible.builtin.template: { src: config.alloy.j2, dest: /etc/alloy/config.alloy, mode: "0644" }
  notify: restart alloy
- name: Enable Alloy
  ansible.builtin.systemd: { name: alloy, enabled: true }
```
(The drop-in dir `/etc/systemd/system/alloy.service.d` is created by the Alloy package; if absent, add a `file: state=directory` task before the drop-in.)

- [ ] **Step 5: lint + commit**
```bash
cd ansible && ansible-lint roles/alloy && ansible-playbook --syntax-check playbooks/site.yml
git add ansible/roles/alloy && git commit -m "feat(ansible): alloy role — ship logs/metrics to Loki/Mimir"
```

---

### Task 7 — staging custom pipeline (aws_ssm push)  (Owner: A)

**Files:** `bitbucket-pipelines.yml` (add `custom: staging-deploy`).

**Interfaces:**
- Consumes: all roles + `site.yml`; OIDC → `learner-atlantis-role`; the **default cloud runner** (`aws_ssm` needs no VPC reachability).
- Produces: a manual pipeline that runs the full playbook over `aws_ssm` against `env=staging`.

- [ ] **Step 1: Add to `pipelines.custom`**
```yaml
    staging-deploy:
      - step:
          name: ansible provision + deploy (staging, via SSM)
          # Default Bitbucket cloud runner — aws_ssm reaches instances via the SSM
          # API + the instance agent, so no in-VPC runner is needed. The cloud
          # runner lacks the AWS CLI / session-manager-plugin, so we install them.
          image: python:3.12-slim
          oidc: true
          script:
            - export AWS_REGION=ap-southeast-3
            - export AWS_WEB_IDENTITY_TOKEN_FILE=$(pwd)/web-identity-token
            - echo "$BITBUCKET_STEP_OIDC_TOKEN" > "$AWS_WEB_IDENTITY_TOKEN_FILE"
            - export AWS_ROLE_ARN=arn:aws:iam::092201262369:role/learner-atlantis-role
            - apt-get update && apt-get install -y --no-install-recommends curl unzip
            - curl -fsSL "https://s3.amazonaws.com/session-manager-downloads/plugin/latest/ubuntu_64bit/session-manager-plugin.deb" -o /tmp/smp.deb && dpkg -i /tmp/smp.deb
            - pip install --quiet ansible-core boto3 awscli
            - cd ansible && ansible-galaxy collection install -r requirements.yml
            - ansible-playbook -i inventory/aws_ec2.yml playbooks/site.yml --limit env_staging
```

- [ ] **Step 2: Validate YAML + commit**
```bash
ruby -ryaml -e 'puts YAML.load_file("bitbucket-pipelines.yml")["pipelines"]["custom"].keys.join(",")'
grep -nE '^[[:space:]]+- .*: ' bitbucket-pipelines.yml || echo "no colon-space trap"
git add bitbucket-pipelines.yml && git commit -m "pipeline(ci): staging-deploy — ansible push via aws_ssm"
```

---

### Task 8 — Packer template (prod) + prod-bake pipeline  (Owner: A)

**Files:** `packer/app.pkr.hcl`, `bitbucket-pipelines.yml` (add `custom: prod-bake`).

**Interfaces:**
- Consumes: `playbooks/bake.yml` (provision roles, no nginx/deploy).
- Produces: tagged `group5-procal-app` AMI for the prod launch template (Task 10).

- [ ] **Step 1: `packer/app.pkr.hcl`**
```hcl
packer {
  required_plugins {
    amazon  = { source = "github.com/hashicorp/amazon", version = "~> 1.3" }
    ansible = { source = "github.com/hashicorp/ansible", version = "~> 1.1" }
  }
}
variable "git_sha" { type = string  default = "dev" }
source "amazon-ebs" "app" {
  region        = "ap-southeast-3"
  instance_type = "t3.small"
  ssh_username  = "ubuntu"
  ami_name      = "group5-procal-app-${var.git_sha}"
  source_ami_filter {
    filters     = { name = "ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*", root-device-type = "ebs" }
    owners      = ["099720109477"]
    most_recent = true
  }
  tags = { Name = "group5-procal-app", role = "app", built = var.git_sha, Owner = "group5" }
}
build {
  sources = ["source.amazon-ebs.app"]
  provisioner "ansible" {
    playbook_file = "${path.root}/../ansible/playbooks/bake.yml"
    galaxy_file   = "${path.root}/../ansible/requirements.yml"
    user          = "ubuntu"
  }
}
```

- [ ] **Step 2: Add `custom: prod-bake`** (OIDC → learner-atlantis-role; see plan `2026-06-27-packer-ansible-app-ami.md` Task 9 for the alpine+packer install block)
```yaml
    prod-bake:
      - step:
          name: bake group5-procal-app AMI (prod)
          oidc: true
          image: alpine:3.20
          script:
            - apk add --no-cache curl unzip python3 py3-pip openssh-client
            - pip install --break-system-packages ansible-core
            - curl -fsSL https://releases.hashicorp.com/packer/1.11.2/packer_1.11.2_linux_amd64.zip -o /tmp/p.zip && unzip -o /tmp/p.zip -d /usr/local/bin
            - echo "$BITBUCKET_STEP_OIDC_TOKEN" > /tmp/web-identity-token
            - export AWS_ROLE_ARN=arn:aws:iam::092201262369:role/learner-atlantis-role AWS_WEB_IDENTITY_TOKEN_FILE=/tmp/web-identity-token AWS_REGION=ap-southeast-3
            - cd packer && packer init app.pkr.hcl && packer build -var "git_sha=${BITBUCKET_COMMIT:0:7}" app.pkr.hcl
```

- [ ] **Step 3: `packer fmt`/`validate` + YAML check + commit**
```bash
cd packer && packer init app.pkr.hcl && packer fmt -check app.pkr.hcl && packer validate app.pkr.hcl && cd ..
ruby -ryaml -e 'YAML.load_file("bitbucket-pipelines.yml")'
git add packer bitbucket-pipelines.yml && git commit -m "feat(packer): prod app AMI bake (provision roles) + prod-bake pipeline"
```

---

### Task 9 — prod-deploy pipeline (aws_ssm push + current-sha)  (Owner: A)

**Files:** `bitbucket-pipelines.yml` (add `custom: prod-deploy`).

**Interfaces:**
- Consumes: `deploy.yml`; the baked AMI's `procal-boot.service` handles new instances; this pushes to live prod instances + bumps `current-sha`.
- Produces: a manual prod app deploy.

- [ ] **Step 1: Add `custom: prod-deploy`**
```yaml
    prod-deploy:
      - step:
          name: ansible deploy (prod, via SSM) — manual
          # Default Bitbucket cloud runner — aws_ssm reaches instances via the SSM
          # API + the instance agent, so no in-VPC runner is needed. The cloud
          # runner lacks the AWS CLI / session-manager-plugin, so we install them.
          image: python:3.12-slim
          oidc: true
          trigger: manual
          script:
            - export AWS_REGION=ap-southeast-3
            - export AWS_WEB_IDENTITY_TOKEN_FILE=$(pwd)/web-identity-token
            - echo "$BITBUCKET_STEP_OIDC_TOKEN" > "$AWS_WEB_IDENTITY_TOKEN_FILE"
            - export AWS_ROLE_ARN=arn:aws:iam::092201262369:role/learner-atlantis-role
            - apt-get update && apt-get install -y --no-install-recommends curl unzip
            - curl -fsSL "https://s3.amazonaws.com/session-manager-downloads/plugin/latest/ubuntu_64bit/session-manager-plugin.deb" -o /tmp/smp.deb && dpkg -i /tmp/smp.deb
            - pip install --quiet ansible-core boto3 awscli
            - cd ansible && ansible-galaxy collection install -r requirements.yml
            - ansible-playbook -i inventory/aws_ec2.yml playbooks/deploy.yml --limit env_prod
```

- [ ] **Step 2: YAML check + commit**
```bash
ruby -ryaml -e 'puts YAML.load_file("bitbucket-pipelines.yml")["pipelines"]["custom"].keys.join(",")'
git add bitbucket-pipelines.yml && git commit -m "pipeline(ci): prod-deploy — ansible deploy via aws_ssm (manual)"
```

---

### Task 10 — Terraform: tags, aws_ssm IAM, SSM params, AMI pointer, env files  (Owner: A, with Sherly/Valencia for IAM + env keys)

**Files:** `terraform/modules/instance/*.tf`, `terraform/modules/service-asg/*.tf`, `terraform/envs/staging/*.tf`, `terraform/envs/prod/*.tf`.

**Interfaces:**
- Produces: every app instance tagged `project=procal`, `service=<app>`, `env=<env>` (inventory + SSM targeting); the instance role gains `s3:GetObject`/`PutObject` on the SSM-transfer + artifacts bucket + `ssm:GetParameter`/`PutParameter` on `/group5-procal/<env>/<app>/*`; the `learner-atlantis-role`-assuming runner needs `ssm:StartSession`/`SendCommand` + `ec2:DescribeInstances` (it's the mentor role — confirm, don't edit); `user_data` writes `/etc/procal/<app>.env` (keys from Task 3/4) + `/etc/alloy/endpoints.env`; prod launch template `image_id` ← baked AMI; staging keeps stock Ubuntu.

- [ ] **Step 1: Add tags** to `modules/instance` + `modules/service-asg` (and their callers) so each instance carries `project/service/env`. Validate:
```bash
terraform -chdir=terraform/envs/staging validate && terraform -chdir=terraform/envs/prod validate && terraform fmt -recursive terraform/
```
Expected: valid.

- [ ] **Step 2: Instance IAM** — add customer-managed policies (via `modules/instance-iam`): `s3:GetObject` on `…/group5-procal-artifacts/*`, `ssm:GetParameter`+`PutParameter` on `arn:…:parameter/group5-procal/*`. Re-run validate.

- [ ] **Step 3: `user_data`** writes `/opt/procal/env` (the env name), `/etc/procal/<app>.env` (app keys), `/etc/alloy/endpoints.env`. For prod, also start `procal-boot.service` (baked). Validate + `fmt`.

- [ ] **Step 4: prod launch template** `image_id` from a self-owned `group5-procal-app` AMI data source (overridable `app_ami_id`); staging stays stock Ubuntu. Validate.

- [ ] **Step 5: Commit**
```bash
terraform fmt -recursive terraform/ && git add terraform && git commit -m "feat(tf): instance tags + aws_ssm/artifact IAM + env files + prod baked-AMI pointer"
```

---

### Task 11 — Runbook + CLAUDE.md  (Owner: A)

**Files:** `docs/ansible-pipeline-runbook.md`, `CLAUDE.md`.

- [ ] **Step 1: `docs/ansible-pipeline-runbook.md`** — how to run each pipeline (`staging-deploy`, `prod-bake`, `prod-deploy`), the artifact/SSM contract, the self-signed-cert + iOS-ATS note, and the dynamic-inventory `--limit env_staging`/`env_prod` convention.

- [ ] **Step 2: Update `CLAUDE.md`** — record the model: Ansible roles pushed via `aws_ssm` on staging (stock AMI) + Packer-baked for prod ASGs; nginx self-signed on staging; supersede the all-Packer note; boots stays Lambda.

- [ ] **Step 3: Commit**
```bash
git add docs/ansible-pipeline-runbook.md CLAUDE.md
git commit -m "docs: ansible-pipeline runbook + CLAUDE.md model update"
```

---

## Self-Review

**Spec coverage:** shared roles base/nginx/alloy/maps/dora/deploy (Tasks 1–6) ✓; staging push via aws_ssm + aws_ec2 inventory (Tasks 1,7) ✓; prod Packer bake from provision roles (Task 8) ✓; prod deploy push + boot self-deploy + current-sha (Tasks 2,9) ✓; nginx staging-only self-signed (Task 5, gated in site.yml) ✓; aws_ssm connection (Task 1 group_vars) ✓; dora alembic-before-restart (Tasks 2 hook + 3) ✓; instance tags + IAM + env files + AMI pointer (Task 10) ✓; boots excluded (Global Constraints) ✓; 3-member split (ownership table + per-task owners) ✓.

**Placeholder scan:** no TBD/TODO; every code step has real content; the prod-bake alpine block points to the sibling plan rather than re-pasting (acceptable cross-ref to existing committed content) but the key `packer build` line is shown inline.

**Type/contract consistency:** artifact path `<app>/<sha>.tar.gz`, SSM `/group5-procal/<env>/<app>/current-sha`, `/opt/procal/<app>/current`, `/etc/procal/<app>.env`, `/etc/alloy/endpoints.env`, ports maps 5173 / dora 8000 — identical across Tasks 2,3,4,5,7,9,10. `service`/`env` host vars from tags used consistently in site.yml + roles.

**Deferred (documented, not gaps):** live runs need shared/staging/prod re-provisioned + the apps publishing artifacts; the `aws_ssm` transfer-bucket IAM detail (Task 10 Step 2) to verify against the connection plugin's requirements; whether `learner-atlantis-role` already carries `ssm:StartSession`/`SendCommand` (confirm, can't edit — Packer-side/runner-side workaround if not).
