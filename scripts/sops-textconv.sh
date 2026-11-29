#!/usr/bin/env bash
# git textconv driver: `git diff` / `git log -p` show decrypted secrets
# (only if you hold a key that can decrypt; otherwise the raw ciphertext).
# Enabled by `make hooks`. Git hands us a temp file that may have lost its
# extension, so detect the sops store format from the content.
. "$(dirname "$0")/lib.sh"
f="$1"
if   grep -q  '^sops_version=' "$f";          then t=dotenv
elif grep -q  '^\[sops\]' "$f";               then t=ini
elif grep -Eq '"sops":[[:space:]]*\{' "$f";   then t=json   # json + binary (ssh keys)
else t=yaml
fi
sops decrypt --input-type "$t" --output-type "$t" "$f" 2>/dev/null || cat "$f"
