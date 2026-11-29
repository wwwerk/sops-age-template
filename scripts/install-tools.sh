#!/usr/bin/env bash
# Install the pinned sops + age binaries listed in tools.lock.
#
# Downloads the official GitHub release artifacts and checks each one against
# its SHA256 in tools.lock. Nothing gets installed if a checksum doesn't match.
#
# Usage:
#   scripts/install-tools.sh                  # -> .tools/<os>-<arch>/bin (no sudo)
#   INSTALL_BIN_DIR=/usr/local/bin scripts/install-tools.sh   # e.g. in Docker
#   scripts/install-tools.sh --force          # reinstall even if present
#   scripts/install-tools.sh --print-checksums  # download all platforms, print sums
. "$(dirname "$0")/lib.sh"
# shellcheck source=../tools.lock
. "$REPO_ROOT/tools.lock"

FORCE=0
PRINT=0
for arg in "$@"; do
  case "$arg" in
    --force) FORCE=1 ;;
    --print-checksums) PRINT=1 ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *) die "unknown argument: $arg" ;;
  esac
done

need curl
need tar

BIN_DIR="${INSTALL_BIN_DIR:-$TOOLS_BIN}"
SOPS_BASE="https://github.com/getsops/sops/releases/download/v${SOPS_VERSION}"
AGE_BASE="https://github.com/FiloSottile/age/releases/download/v${AGE_VERSION}"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/sops-age-install.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

fetch() { # url dest
  curl --proto '=https' --tlsv1.2 -fsSL --retry 3 -o "$2" "$1" \
    || die "download failed: $1"
}

verify() { # file expected-sha name
  local actual
  [ -n "$2" ] || die "no pinned checksum for $3 on ${PLATFORM_OS}/${PLATFORM_ARCH} in tools.lock"
  actual="$(sha256_of "$1")"
  if [ "$actual" != "$2" ]; then
    die "checksum MISMATCH for $3
  expected: $2
  actual:   $actual
Refusing to install. Do not bypass this check."
  fi
  log "checksum OK: $3"
}

if [ "$PRINT" = 1 ]; then
  for p in linux_amd64 linux_arm64 darwin_amd64 darwin_arm64; do
    os="${p%_*}"; arch="${p#*_}"
    fetch "$SOPS_BASE/sops-v${SOPS_VERSION}.${os}.${arch}" "$TMP/s"
    fetch "$AGE_BASE/age-v${AGE_VERSION}-${os}-${arch}.tar.gz" "$TMP/a"
    echo "SOPS_SHA256_${p}=$(sha256_of "$TMP/s")"
    echo "AGE_SHA256_${p}=$(sha256_of "$TMP/a")"
  done
  exit 0
fi

current_ok() {
  [ -x "$BIN_DIR/sops" ] && [ -x "$BIN_DIR/age" ] && [ -x "$BIN_DIR/age-keygen" ] || return 1
  "$BIN_DIR/sops" --version 2>/dev/null | grep -q "sops ${SOPS_VERSION}" || return 1
  [ "$("$BIN_DIR/age" --version 2>/dev/null)" = "v${AGE_VERSION}" ] || return 1
}

if [ "$FORCE" = 0 ] && current_ok; then
  log "sops ${SOPS_VERSION} and age ${AGE_VERSION} already installed in $BIN_DIR"
  exit 0
fi

KEY="${PLATFORM_OS}_${PLATFORM_ARCH}"
sops_var="SOPS_SHA256_${KEY}"
age_var="AGE_SHA256_${KEY}"

log "platform: ${PLATFORM_OS}/${PLATFORM_ARCH} -> $BIN_DIR"

# --- sops -------------------------------------------------------------------
sops_asset="sops-v${SOPS_VERSION}.${PLATFORM_OS}.${PLATFORM_ARCH}"
log "downloading $sops_asset"
fetch "$SOPS_BASE/$sops_asset" "$TMP/sops"
verify "$TMP/sops" "${!sops_var:-}" "$sops_asset"

# --- age --------------------------------------------------------------------
age_asset="age-v${AGE_VERSION}-${PLATFORM_OS}-${PLATFORM_ARCH}.tar.gz"
log "downloading $age_asset"
fetch "$AGE_BASE/$age_asset" "$TMP/age.tar.gz"
verify "$TMP/age.tar.gz" "${!age_var:-}" "$age_asset"
mkdir -p "$TMP/age-x"
tar -xzf "$TMP/age.tar.gz" -C "$TMP/age-x"

# --- install ----------------------------------------------------------------
mkdir -p "$BIN_DIR"
install -m 0755 "$TMP/sops"                "$BIN_DIR/sops"
install -m 0755 "$TMP/age-x/age/age"        "$BIN_DIR/age"
install -m 0755 "$TMP/age-x/age/age-keygen" "$BIN_DIR/age-keygen"

current_ok || die "installed binaries failed the version self-check"
log "installed: $("$BIN_DIR/sops" --version | head -n1), age $("$BIN_DIR/age" --version)"
