# dora — env contract & deploy notes (Member C → Member A)

Handoff for wiring the `dora` role into Terraform `user_data`, the artifact build, and
the deploy flow. Facts verified against the app repo `dora-learner-5` (`app/config.py`,
`app/main.py`, `alembic/`), not the design doc — where the two disagree, this wins.

## 1. `/etc/procal/dora.env` — keys Terraform `user_data` must write

dora's `app/config.py` loads these via `pydantic-settings` from the process env
(systemd `EnvironmentFile=/etc/procal/dora.env`). All are non-sensitive.

| Key | Example | Notes |
|---|---|---|
| `APP_ENV` | `production` | `development` \| `test` \| `production`. `test` short-circuits AWS. |
| `MAPS_URL` | `https://group5-procal.devopsinstitute.id` | Load-bearing: only CORS origin **and** approval-email deep-link base. |
| `SECRET_NAME` | `group5-procal-prod-dora-sm` | Secrets Manager secret **name** (see §4). |
| `AWS_REGION` | `ap-southeast-3` | Region for Secrets Manager / SNS / SQS clients. |
| `RDS_HOST` | `group5-procal-prod-rds.…ap-southeast-3.rds.amazonaws.com` | Host only; URL is built in-app. |
| `DB_SSL_CA` | `/opt/procal/dora/current/global-bundle.pem` or `""` | Path to RDS CA bundle; empty = no TLS. |
| `JWT_ALGORITHM` | `HS256` | |
| `JWT_EXPIRE_MINUTES` | `60` | int. |
| `SQS_QUEUE_URL` | `https://sqs.ap-southeast-3.amazonaws.com/092201262369/group5-procal-prod-boots-notifications` | boots notifications. |
| `SNS_TOPIC_ARN` | `arn:aws:sns:ap-southeast-3:092201262369:procal-domain-events` | Outbox relay domain events. |
| `OUTBOX_POLL_INTERVAL` | `5.0` | float, seconds. |
| `BOOTSTRAP_ADMIN_EMAIL` / `_NAME` | `dvsantoso26@dev1.idserve.net` / `Admin` | Seeded on startup; admin self-heals to `admin` role. |
| `BOOTSTRAP_PM_EMAIL` / `_NAME` | … / `PM` | Optional. |
| `BOOTSTRAP_APPROVER_EMAIL` / `_NAME` | … / `Approver` | Optional. |

**Corrections vs the team guide:**
- It is **`SECRET_NAME` (a name), not `RDS_SECRET_ARN`.** There is no `RDS_SECRET_ARN` in the app.
- **`DATABASE_URL` and `JWT_SECRET` are NOT in the env file.** dora fetches them at runtime from
  Secrets Manager (`SECRET_NAME`) via the instance role. Do not put them in `user_data`.
- The `BOOTSTRAP_*` keys exist and are omitted from the guide — include at least the admin pair.

## 2. Artifact must vendor its dependencies

The `dora` role + unit run `/usr/bin/python3.12 -m uvicorn …` with
`PYTHONPATH=/opt/procal/dora/current/vendor` and do **no on-box `pip install`** (build-once /
Packer-bake: a replaced ASG instance must come up ready). So the artifact must be self-contained:

- **Artifact:** `s3://group5-procal-artifacts/dora/<sha>.tar.gz` must include a top-level `vendor/`
  dir with all deps: `pip install -r requirements.txt --target vendor/` at build time.
- Today the dora build tarball is `app alembic alembic.ini requirements.txt seed.py` (no `vendor/`).
  **The dora app repo's build step must add the vendoring step** — coordinate with the app team.

## 3. Migrations run in the deploy hook (currently inert)

Decision: migrations run in `/opt/procal/hooks/dora.sh` (`alembic upgrade head`), **once per
invocation of `pull-and-restart.sh`** — i.e. each staging-deploy, each prod-deploy, and each ASG
instance boot via `procal-boot.service`. `set -euo pipefail` aborts a failed migration **before**
the symlink flip + restart, so the old version keeps serving. No separate migrate pipeline step.

**The hook ships as a NO-OP today.** Arming it requires two changes **in the dora app repo**:
1. Commit real migrations under `alembic/versions/` (today only `.gitkeep`; schema is auto-created
   at startup via `Base.metadata.create_all` in `app/main.py`).
2. Wire `alembic/env.py` to read the real `DATABASE_URL` (today `alembic.ini` hardcodes
   `sqlite+aiosqlite:///./dora.db`) **and** take a `pg_advisory_xact_lock` at the start of the
   migration so concurrent ASG-boot migrations serialize instead of racing.

**Discipline:** write **expand/contract (backward-compatible)** migrations — during a rolling prod
deploy, old instances run old code against the new schema until they roll; the advisory lock does
not fix that (it only serializes concurrent migrations).

## 4. Open items / flags (not in the role; mostly Valencia + app team)

- **Secret shape mismatch (Valencia / Terraform):** `app/config.py` reads `DB_PASSWORD` +
  `JWT_SECRET` from `SECRET_NAME`, but `envs/prod/data.tf` writes the dora secret with
  `username/password/host/port/engine/dbname` and **no `JWT_SECRET`** → prod dora crashes at
  import. Fix the Terraform secret shape (add `DB_PASSWORD`, `JWT_SECRET`) separately.
- **DB / user names:** app builds `postgresql+asyncpg://dora:…@RDS_HOST:5432/dora` — fixed user
  `dora`, db `dora`. Confirm the RDS actually has that role + database.
- **Instance IAM the dora box needs** (Sherly / instance-iam): `secretsmanager:GetSecretValue` on
  the dora secret, `sns:Publish` (`procal-domain-events`), `sqs:SendMessage` (boots queue),
  `s3:GetObject` (artifacts bucket), `ssm:GetParameter`/`PutParameter` (`/group5-procal/*`).

## Sources
`dora-learner-5/app/config.py` (env keys + secret loading), `app/main.py` (lifespan
`create_all`, `/health`), `alembic/env.py` + `alembic.ini` (SQLite URL), the app's
`bitbucket-pipelines.yml` (tarball contents), and `scripts/dora.deploy.conf` (prod env example).
