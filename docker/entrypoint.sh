#!/usr/bin/env bash
set -euo pipefail
if [ ! -r "${SOPS_AGE_KEY_FILE:-/run/secrets/age_key}" ]; then
  echo "WARN: no readable age identity at ${SOPS_AGE_KEY_FILE:-/run/secrets/age_key}; secrets won't decrypt." >&2
  echo "      Start with 'make dev-up' (sets AGE_KEY_FILE) or see README > Remote dev env." >&2
fi
exec "$@"
