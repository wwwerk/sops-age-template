#!/usr/bin/env bash
# Guard rail against committing plaintext secrets.
#
#   scripts/check-secrets.sh --staged     # pre-commit hook mode (checks the index)
#   scripts/check-secrets.sh --all        # every tracked + untracked, non-ignored file
#   scripts/check-secrets.sh FILE...      # specific files on disk
#
# Fails if:
#   * a file under secrets/ is not sops-encrypted (*.pub, .gitkeep, README excepted)
#   * any file contains an age private key or a PEM/OpenSSH private key block
. "$(dirname "$0")/lib.sh"
cd "$REPO_ROOT"

MODE=files
case "${1:-}" in
  --staged) MODE=staged; shift ;;
  --all) MODE=all; shift ;;
esac

file_list() {
  case "$MODE" in
    staged) git diff --cached --name-only --diff-filter=ACMR ;;
    all) git ls-files --cached --others --exclude-standard ;;
    files) for f in "$@"; do echo "$f"; done ;;
  esac
}

content_of() {
  if [ "$MODE" = staged ]; then git show ":$1" 2>/dev/null; else cat "$1" 2>/dev/null; fi
}

AGE_PRIV_RE='AGE-SECRET-KEY-1[0-9A-Z]{50,}'
PEM_PRIV_RE='-----BEGIN [A-Z ]*PRIVATE KEY-----'
SOPS_META_RE='(^sops_version=|"sops":[[:space:]]*\{|^sops:|^\[sops\])'

fail=0
while IFS= read -r f; do
  [ -n "$f" ] || continue
  [ -f "$f" ] || [ "$MODE" = staged ] || continue
  body="$(content_of "$f" | LC_ALL=C tr -d '\000')" || true

  if printf '%s' "$body" | LC_ALL=C grep -Eq -- "$AGE_PRIV_RE"; then
    echo "BLOCKED: $f contains an age PRIVATE key" >&2; fail=1
  fi
  if printf '%s' "$body" | LC_ALL=C grep -Eq -- "$PEM_PRIV_RE"; then
    if ! printf '%s' "$body" | LC_ALL=C grep -Eq -- "$SOPS_META_RE"; then
      echo "BLOCKED: $f contains a plaintext private key" >&2; fail=1
    fi
  fi

  case "$f" in
    secrets/*)
      case "$(basename "$f")" in .gitkeep|*.pub|README*) continue ;; esac
      if ! printf '%s' "$body" | LC_ALL=C grep -Eq -- "$SOPS_META_RE"; then
        echo "BLOCKED: $f is under secrets/ but is NOT sops-encrypted" >&2; fail=1
      fi ;;
  esac
done <<LIST
$(file_list "$@")
LIST

if [ "$fail" != 0 ]; then
  echo "Commit aborted. Encrypt with sops (see README) or unstage the file." >&2
  exit 1
fi
[ "$MODE" = staged ] || log "no plaintext secrets found"
