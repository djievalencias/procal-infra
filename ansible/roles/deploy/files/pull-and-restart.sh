#!/usr/bin/env bash
set -euo pipefail
APP="$1"; SHA="$2"
[ -n "${APP:-}" ] && [ -n "${SHA:-}" ] || { echo "usage: $0 <app> <sha>" >&2; exit 1; }

REGION=ap-southeast-3
BUCKET=group5-procal-artifacts
KEEP=5 # releases to retain per app
ENV="$(cat /opt/procal/env 2>/dev/null || echo unknown)"
CURRENT="/opt/procal/${APP}/current"
REL="/opt/procal/${APP}/releases/${SHA}"

# Idempotent no-op: procal-boot re-runs this on every boot. If this SHA is
# already the live release AND the service is healthy, don't re-download or
# bounce it — a reboot shouldn't cause a needless pull + restart.
if [ "$(readlink "$CURRENT" 2>/dev/null || true)" = "$REL" ] \
  && systemctl is-active --quiet "${APP}.service"; then
  echo "pull-and-restart: ${APP} already on ${SHA} and active — nothing to do"
  exit 0
fi

# Fresh extract so a prior partial/corrupt release can't leave stale files.
# Safe: an actively-serving release short-circuits above, so this never wipes
# the release currently being served.
rm -rf "$REL"
install -d "$REL"
aws s3 cp "s3://${BUCKET}/${APP}/${SHA}.tar.gz" "/tmp/${APP}-${SHA}.tgz" --region "$REGION"
tar xzf "/tmp/${APP}-${SHA}.tgz" -C "$REL"
rm -f "/tmp/${APP}-${SHA}.tgz"

# App release hook (e.g. dora migrations). Runs BEFORE the symlink flip, so a
# failed hook (set -e) aborts here and the previous release keeps serving.
[ -x "/opt/procal/hooks/${APP}.sh" ] && "/opt/procal/hooks/${APP}.sh" "$REL"

ln -sfn "$REL" "$CURRENT"
aws ssm put-parameter --overwrite --name "/group5-procal/${ENV}/${APP}/current-sha" \
  --value "$SHA" --type String --region "$REGION" || true
systemctl restart "${APP}.service"

# Prune old releases, keeping the newest $KEEP by mtime; never remove the live
# one (it is the newest, so this is belt-and-suspenders). find+sort (not ls) to
# satisfy shellcheck SC2012 and handle any dir name robustly.
live="$(readlink "$CURRENT" 2>/dev/null || true)"
find "/opt/procal/${APP}/releases" -mindepth 1 -maxdepth 1 -type d -printf '%T@ %p\n' 2>/dev/null \
  | sort -rn | tail -n +$((KEEP + 1)) | cut -d' ' -f2- | while IFS= read -r old; do
  [ "$old" = "$live" ] && continue
  rm -rf "$old"
done
