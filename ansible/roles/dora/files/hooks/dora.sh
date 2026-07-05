#!/usr/bin/env bash
set -euo pipefail

REL="${1:?usage: dora.sh <release_dir>}"
cd "$REL"

echo "dora deploy hook: migrations not armed yet (alembic not wired to DATABASE_URL); schema auto-creates at startup — skipping."

# Idempotent bootstrap seed. dora's own startup (app/main.py lifespan) only
# create_all()s the tables and *elevates* an existing BOOTSTRAP_ADMIN_EMAIL user
# to admin — it never CREATES users or the rate catalog. seed.py does: it upserts
# the bootstrap users (admin/pm/approver) + the default rate catalog + multipliers.
# Without this, a fresh DB has zero users, so POST /auth/request-login silently
# no-ops for EVERY email (the anti-enumeration 200) and no login code is ever
# mailed — the app looks the user up, finds nothing, and returns success. Runs on
# every deploy AND every boot (procal-boot -> pull-and-restart -> this hook);
# seed.py is idempotent so repeats are cheap ("Already up to date").
# NOTE: python3.12 must match the app interpreter (dora_python_version) so the
# vendored deps load.
ENV_FILE=/etc/procal/dora.env
if [ -f "$ENV_FILE" ] && [ -f "$REL/seed.py" ]; then
  echo "dora deploy hook: seeding bootstrap data (idempotent)…"
  # Non-fatal on purpose: a transient DB blip must not abort a code deploy (this
  # hook runs before the symlink flip, so a hard failure would keep the previous
  # release serving). seed.py is idempotent, so the next deploy/boot retries;
  # failures are logged loudly for an operator to notice. Guarding it in an `if`
  # also shields it from the script's `set -e`.
  # shellcheck disable=SC1090  # env file path is fixed at runtime, not analyzable here
  if ( set -a; . "$ENV_FILE"; set +a
       PYTHONPATH="$REL/vendor" /usr/bin/python3.12 "$REL/seed.py" ); then
    echo "dora deploy hook: seed OK."
  else
    echo "dora deploy hook: WARNING — seed failed; continuing. Check DB reachability + $ENV_FILE (will retry next deploy)." >&2
  fi
else
  echo "dora deploy hook: $ENV_FILE or seed.py absent — skipping seed."
fi
