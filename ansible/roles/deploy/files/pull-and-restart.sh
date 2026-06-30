#!/usr/bin/env bash
set -euo pipefail
APP="$1"; SHA="$2"
[ -n "${APP:-}" ] && [ -n "${SHA:-}" ] || { echo "usage: $0 <app> <sha>" >&2; exit 1; }
REGION=ap-southeast-3; BUCKET=group5-procal-artifacts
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
