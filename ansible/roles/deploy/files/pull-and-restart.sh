#!/usr/bin/env bash
set -euo pipefail
APP="$1"; SHA="$2"
[ -n "${APP:-}" ] && [ -n "${SHA:-}" ] || { echo "usage: $0 <app> <sha>" >&2; exit 1; }

REGION=ap-southeast-3
BUCKET=group5-procal-artifacts
KEEP=5 # releases to retain per app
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
# Deliberately NO current-sha write-back: hosts converge toward the pointer,
# they never write it (ADR 0001). Writers are app CI (staging) and the
# prod-deploy pipeline (prod). A manual one-box run stays local — the next
# boot/deploy converges this box back to the pointer.
systemctl restart "${APP}.service"

# Health gate: a deploy that leaves the app dead must FAIL VISIBLY (red SSM
# command / pipeline step), not exit 0 into a silent crash-loop. Terraform
# writes HEALTH_URL into /etc/procal/<app>.env; grep (not source) so nothing
# from the env file is ever executed. Without a HEALTH_URL, fall back to
# checking the unit is active. Runs after the symlink flip on purpose — the
# pointer already records the desired state; on failure the operator promotes
# the previous id.
HEALTH_URL="$(grep -E '^HEALTH_URL=' "/etc/procal/${APP}.env" 2>/dev/null | head -1 | cut -d= -f2- || true)"
for i in $(seq 1 20); do
  if [ -n "$HEALTH_URL" ]; then
    curl -fsS --max-time 3 "$HEALTH_URL" >/dev/null 2>&1 && { echo "pull-and-restart: ${APP} ${SHA} healthy (${HEALTH_URL})"; break; }
  else
    systemctl is-active --quiet "${APP}.service" && { echo "pull-and-restart: ${APP} ${SHA} active (no HEALTH_URL — unit check only)"; break; }
  fi
  [ "$i" -eq 20 ] && { echo "pull-and-restart: HEALTH CHECK FAILED for ${APP} ${SHA} — check: journalctl -u ${APP} -n 100 --no-pager" >&2; exit 1; }
  sleep 2
done

# Prune old releases, keeping the newest $KEEP by mtime; never remove the live
# one (it is the newest, so this is belt-and-suspenders). find+sort (not ls) to
# satisfy shellcheck SC2012 and handle any dir name robustly.
live="$(readlink "$CURRENT" 2>/dev/null || true)"
find "/opt/procal/${APP}/releases" -mindepth 1 -maxdepth 1 -type d -printf '%T@ %p\n' 2>/dev/null \
  | sort -rn | tail -n +$((KEEP + 1)) | cut -d' ' -f2- | while IFS= read -r old; do
  [ "$old" = "$live" ] && continue
  rm -rf "$old"
done
