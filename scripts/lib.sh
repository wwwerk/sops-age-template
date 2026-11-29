# shellcheck shell=bash
# Shared helpers. Sourced by every script in scripts/.
#
# Compatibility: must run on bash 3.2 (macOS 11 Big Sur default /bin/bash),
# so no associative arrays, mapfile, ${var,,}, or empty-array expansion
# under `set -u`.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RECIPIENTS_DIR="$REPO_ROOT/keys/recipients"
SECRETS_DIR="$REPO_ROOT/secrets"

# Use one key location on every OS. (sops' own default on macOS is
# ~/Library/Application Support/sops/age/keys.txt, which is easy to miss.)
# Only export it if the file exists: sops hard-fails on a missing
# SOPS_AGE_KEY_FILE, which would break users who decrypt with an SSH key only.
DEFAULT_AGE_KEY_FILE="$HOME/.config/sops/age/keys.txt"
if [ -z "${SOPS_AGE_KEY_FILE:-}" ] && [ -f "$DEFAULT_AGE_KEY_FILE" ]; then
  export SOPS_AGE_KEY_FILE="$DEFAULT_AGE_KEY_FILE"
fi
AGE_KEY_FILE_PATH="${SOPS_AGE_KEY_FILE:-$DEFAULT_AGE_KEY_FILE}"

log()  { printf '==> %s\n' "$*" >&2; }
warn() { printf 'WARN: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

detect_platform() {
  local os arch
  os="$(uname -s | tr '[:upper:]' '[:lower:]')"
  arch="$(uname -m)"
  case "$os" in linux|darwin) ;; *) die "unsupported OS: $os" ;; esac
  case "$arch" in
    x86_64|amd64)  arch=amd64 ;;
    aarch64|arm64) arch=arm64 ;;
    *) die "unsupported architecture: $arch" ;;
  esac
  PLATFORM_OS="$os"
  PLATFORM_ARCH="$arch"
}

detect_platform
# Per-platform dir so a repo bind-mounted into a Linux container from a Mac
# never puts darwin binaries on the container's PATH.
TOOLS_BIN="${TOOLS_BIN:-$REPO_ROOT/.tools/${PLATFORM_OS}-${PLATFORM_ARCH}/bin}"
export PATH="$TOOLS_BIN:$PATH"

need() {
  command -v "$1" >/dev/null 2>&1 || die "'$1' not found. Run: make install"
}

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}

# Environments are defined by the files keys/recipients/<env>.txt
list_envs() {
  local f
  for f in "$RECIPIENTS_DIR"/*.txt; do
    [ -e "$f" ] || continue
    basename "$f" .txt
  done
}

require_env() {
  [ -n "${1:-}" ] || die "missing environment name (one of: $(list_envs | tr '\n' ' '))"
  [ -f "$RECIPIENTS_DIR/$1.txt" ] || die "unknown environment '$1' (no keys/recipients/$1.txt)"
}

# Print one normalized recipient per line for an environment.
# Accepts lines like:
#   age1...                       # label
#   ssh-ed25519 AAAA... comment
read_recipients() {
  local file="$RECIPIENTS_DIR/$1.txt" line kind key
  [ -f "$file" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%%#*}"
    # shellcheck disable=SC2086
    set -- $line
    [ $# -gt 0 ] || continue
    kind="$1"
    case "$kind" in
      age1*) printf '%s\n' "$kind" ;;
      ssh-ed25519|ssh-rsa)
        key="${2:-}"
        [ -n "$key" ] || die "malformed ssh recipient in $file"
        printf '%s %s\n' "$kind" "$key" ;;
      *) die "unrecognized recipient '$kind' in $file" ;;
    esac
  done < "$file"
}

# All sops-managed files for an environment (skip placeholders/public keys).
list_secret_files() {
  local dir="$SECRETS_DIR/$1"
  [ -d "$dir" ] || return 0
  find "$dir" -type f ! -name '.gitkeep' ! -name '*.pub' ! -name 'README*' | sort
}
