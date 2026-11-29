#!/usr/bin/env bash
# Create your personal age identity (private key) if one doesn't exist yet,
# then print its public key (recipient) for sharing.
#
# Your private key stays at $SOPS_AGE_KEY_FILE (default
# ~/.config/sops/age/keys.txt). NEVER commit or share it. Share only the age1...
# public key it prints.
#
# Usage: scripts/keygen.sh [--pubkey-only]
. "$(dirname "$0")/lib.sh"
need age-keygen

KEY_FILE="$AGE_KEY_FILE_PATH"

if [ "${1:-}" != "--pubkey-only" ]; then
  if [ -f "$KEY_FILE" ]; then
    log "identity already exists: $KEY_FILE (not overwriting)"
  else
    mkdir -p "$(dirname "$KEY_FILE")"
    chmod 700 "$(dirname "$KEY_FILE")"
    ( umask 077; age-keygen -o "$KEY_FILE" 2>/dev/null )
    chmod 600 "$KEY_FILE"
    log "created new identity: $KEY_FILE"
    warn "BACK THIS FILE UP somewhere safe (e.g. a password manager). If you lose it you lose access."
  fi
fi

[ -f "$KEY_FILE" ] || die "no identity at $KEY_FILE. Run: make keygen"

# Warn if the key file can be read by others.
perms="$(ls -l "$KEY_FILE" | cut -c1-10)"
case "$perms" in
  -rw-------|-r--------) ;;
  *) warn "$KEY_FILE has permissions $perms. Fix with: chmod 600 '$KEY_FILE'" ;;
esac

log "your public key (safe to share / commit to keys/recipients/<env>.txt):"
age-keygen -y "$KEY_FILE"
