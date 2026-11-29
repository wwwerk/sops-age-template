#!/usr/bin/env bash
# Everyday secret operations. Plaintext never gets written into the repo.
#
# Usage:
#   scripts/secrets.sh new  <env>                   # create secrets/<env>/app.enc.env from templates/app.env.example
#   scripts/secrets.sh edit <env> [file]            # open in $EDITOR (decrypted in memory, re-encrypted on save)
#   scripts/secrets.sh view <env> [file]            # print decrypted to stdout
#   scripts/secrets.sh exec <env> <command...>      # run command with secrets as env vars
#   scripts/secrets.sh rotate <env>                 # new data key for every file in env
#   scripts/secrets.sh ssh-add  <env> <name> <private-key-file>   # encrypt an SSH private key
#   scripts/secrets.sh ssh-load <env> <name> [lifetime]           # decrypt straight into ssh-agent
#   scripts/secrets.sh ssh-export <env> <name> <dest>             # write key to dest (mode 600)
. "$(dirname "$0")/lib.sh"
need sops
cd "$REPO_ROOT"

default_file() { echo "secrets/$1/app.enc.env"; }

pick_file() { # env [file]
  local f="${2:-$(default_file "$1")}"
  [ -f "$f" ] || die "$f does not exist (create it with: make new ENV=$1)"
  echo "$f"
}

cmd_new() {
  local env="${1:-}" dest
  require_env "$env"
  dest="$(default_file "$env")"
  [ -e "$dest" ] && die "$dest already exists. Use: make edit ENV=$env"
  [ -n "$(read_recipients "$env")" ] || die "$env has no recipients. Run: make add-recipient ENV=$env KEY=<pubkey>"
  "$REPO_ROOT/scripts/recipients.sh" render
  # --filename-override picks the creation rule + format for the destination
  # path while reading the (non-secret) example as input.
  sops encrypt --filename-override "$dest" templates/app.env.example > "$dest.tmp"
  mv "$dest.tmp" "$dest"
  log "created $dest. Edit real values with: make edit ENV=$env"
}

cmd_edit()   { require_env "${1:-}"; sops edit "$(pick_file "$@")"; }
cmd_view()   { require_env "${1:-}"; sops decrypt "$(pick_file "$@")"; }

cmd_exec() {
  local env="${1:-}"; require_env "$env"; shift
  [ $# -gt 0 ] || die "usage: exec <env> <command...>"
  sops exec-env "$(default_file "$env")" "$*"
}

cmd_rotate() {
  local env="${1:-}" f
  require_env "$env"
  "$REPO_ROOT/scripts/recipients.sh" render
  for f in $(list_secret_files "$env"); do
    f="${f#"$REPO_ROOT"/}"
    log "rotating data key: $f"
    sops rotate --in-place "$f"
  done
  warn "Data keys rotated. If someone lost access, ALSO change the underlying credentials (API tokens, passwords, SSH keys)."
}

ssh_path() { echo "secrets/$1/ssh/$2.sops"; }

cmd_ssh_add() {
  local env="${1:-}" name="${2:-}" src="${3:-}" dest
  require_env "$env"
  [ -n "$name" ] && [ -f "$src" ] || die "usage: ssh-add <env> <name> <private-key-file>"
  case "$name" in *[!A-Za-z0-9._-]*) die "name may only contain A-Z a-z 0-9 . _ -" ;; esac
  dest="$(ssh_path "$env" "$name")"
  "$REPO_ROOT/scripts/recipients.sh" render
  sops encrypt --input-type binary --output-type json \
    --filename-override "$dest" "$src" > "$dest.tmp"
  mv "$dest.tmp" "$dest"
  if command -v ssh-keygen >/dev/null 2>&1; then
    ssh-keygen -y -f "$src" > "secrets/$env/ssh/$name.pub" 2>/dev/null || true
  fi
  log "encrypted $src -> $dest"
  warn "Delete or secure the plaintext original ($src) if it isn't needed elsewhere."
}

decrypt_ssh() { # env name
  local f; f="$(ssh_path "$1" "$2")"
  [ -f "$f" ] || die "$f not found"
  sops decrypt --input-type binary --output-type binary "$f"
}

cmd_ssh_load() {
  local env="${1:-}" name="${2:-}" life="${3:-}"
  require_env "$env"; [ -n "$name" ] || die "usage: ssh-load <env> <name> [lifetime e.g. 8h]"
  need ssh-add
  [ -n "${SSH_AUTH_SOCK:-}" ] || die "no ssh-agent running (try: eval \"\$(ssh-agent -s)\")"
  if [ -n "$life" ]; then
    decrypt_ssh "$env" "$name" | ssh-add -t "$life" -
  else
    decrypt_ssh "$env" "$name" | ssh-add -
  fi
}

cmd_ssh_export() {
  local env="${1:-}" name="${2:-}" dest="${3:-}"
  require_env "$env"; [ -n "$name" ] && [ -n "$dest" ] || die "usage: ssh-export <env> <name> <dest>"
  case "$(cd "$(dirname "$dest")" 2>/dev/null && pwd)/" in
    "$REPO_ROOT"/*) die "refusing to write a plaintext key inside the repository" ;;
  esac
  ( umask 077; decrypt_ssh "$env" "$name" > "$dest" )
  chmod 600 "$dest"
  log "wrote $dest (mode 600)"
}

sub="${1:-}"; [ $# -gt 0 ] && shift
case "$sub" in
  new) cmd_new "$@" ;;
  edit) cmd_edit "$@" ;;
  view) cmd_view "$@" ;;
  exec) cmd_exec "$@" ;;
  rotate) cmd_rotate "$@" ;;
  ssh-add) cmd_ssh_add "$@" ;;
  ssh-load) cmd_ssh_load "$@" ;;
  ssh-export) cmd_ssh_export "$@" ;;
  *) sed -n '2,13p' "$0"; exit 1 ;;
esac
