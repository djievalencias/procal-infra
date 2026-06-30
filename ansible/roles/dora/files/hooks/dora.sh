#!/usr/bin/env bash
set -euo pipefail

REL="${1:?usage: dora.sh <release_dir>}"
cd "$REL"

echo "dora deploy hook: migrations not armed yet (alembic not wired to DATABASE_URL); schema auto-creates at startup — skipping."