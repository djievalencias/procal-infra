#!/usr/bin/env bash
# Procal generic rollout — pull a published artifact from S3, activate it
# atomically, run any service-specific steps, then restart the unit.
#
# Baked onto every app AMI at /opt/procal/pull-and-restart.sh by the `common`
# Ansible role. Invoked by the maps/dora pipelines via SSM AWS-RunShellScript:
#
#     /opt/procal/pull-and-restart.sh <service> <commit-sha>
#
# SSM runs this as root; app-owned work drops to the service user via runuser.
# Build-once / deploy-many: the artifact was published by the `main` build to
# s3://group5-procal-artifacts/<service>/<sha>.tar.gz — this never rebuilds.
set -euo pipefail

SVC="${1:?usage: pull-and-restart.sh <service> <commit-sha>}"
SHA="${2:?usage: pull-and-restart.sh <service> <commit-sha>}"

case "$SVC" in
  maps | dora) ;;
  *) echo "pull-and-restart: unknown service '$SVC' (expected: maps|dora)" >&2; exit 2 ;;
esac

BUCKET="group5-procal-artifacts"
REGION="${AWS_REGION:-ap-southeast-3}"
ROOT="/opt/${SVC}"
RELEASE="${ROOT}/releases/${SHA}"
CURRENT="${ROOT}/current"
KEY="${SVC}/${SHA}.tar.gz"
TARBALL="/tmp/${SVC}-${SHA}.tar.gz"

log() { echo "[pull-and-restart] $(date -u +%FT%TZ) $*"; }
trap 'rm -f "$TARBALL"' EXIT

# 1. Fetch the immutable artifact (idempotent: reuse an already-extracted release).
if [ -d "$RELEASE" ]; then
  log "release ${SVC}@${SHA} already present — reusing"
else
  log "fetching s3://${BUCKET}/${KEY}"
  aws s3 cp "s3://${BUCKET}/${KEY}" "$TARBALL" --region "$REGION"
  install -d -o "$SVC" -g "$SVC" -m 0755 "$RELEASE"
  tar -xzf "$TARBALL" -C "$RELEASE"
  chown -R "$SVC:$SVC" "$RELEASE"
fi

# 2. Service-specific pre-activation. dora is schema-first: migrate BEFORE cutover
#    so a bad migration aborts the deploy without disturbing the live release.
#    Vendored deps (incl. alembic) resolve via PYTHONPATH on the release's vendor/.
if [ "$SVC" = "dora" ]; then
  log "alembic upgrade head"
  (
    cd "$RELEASE" &&
      runuser -u "$SVC" -- env "PYTHONPATH=${RELEASE}/vendor" \
        "${ROOT}/shared/venv/bin/python" -m alembic upgrade head
  )
fi

# 3. Activate atomically: current -> releases/<sha>.
ln -sfn "$RELEASE" "$CURRENT"
chown -h "$SVC:$SVC" "$CURRENT"

# 4. Restart and confirm the unit actually came up.
log "restart ${SVC}.service"
systemctl restart "${SVC}.service"
sleep 3
if systemctl is-active --quiet "${SVC}.service"; then
  log "deployed ${SVC}@${SHA} — ${SVC}.service is active"
else
  log "ERROR: ${SVC}.service failed to start after deploying ${SHA}"
  systemctl status "${SVC}.service" --no-pager -l | tail -n 20 || true
  exit 1
fi
