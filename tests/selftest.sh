#!/usr/bin/env bash
# Hermetic end-to-end test. It runs in a throwaway copy of the repo with a fake
# $HOME and throwaway keys, so it never touches your real keys or secrets.
#
#   alice  - age key, recipient of dev + staging + prod
#   bob    - age key, recipient of dev only (later revoked)
#   carol  - ssh-ed25519 key, recipient of dev
#   mallory- age key, recipient of nothing
set -euo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
. "$SRC/scripts/lib.sh"
export TOOLS_BIN
need sops; need age; need age-keygen; need ssh-keygen

T="$(mktemp -d "${TMPDIR:-/tmp}/sops-age-selftest.XXXXXX")"
AGENT_DIR=
cleanup() {
  if [ -n "${SSH_AGENT_PID:-}" ] && [ -n "$AGENT_DIR" ]; then ssh-agent -k >/dev/null 2>&1 || true; fi
  rm -rf "$T" ${AGENT_DIR:+"$AGENT_DIR"}
}
trap cleanup EXIT
export HOME="$T/home"; mkdir -p "$HOME"
unset SOPS_AGE_KEY SOPS_AGE_SSH_PRIVATE_KEY_FILE
W="$T/repo"; mkdir -p "$W"
(cd "$SRC" && tar --exclude=./.git --exclude=./.tools -cf - .) | (cd "$W" && tar -xf -)
cd "$W"
rm -f .sops.yaml; find secrets -type f ! -name .gitkeep -delete
for e in dev staging prod; do : > "keys/recipients/$e.txt"; done

pass=0
ok()   { pass=$((pass+1)); printf '  ok  %s\n' "$*"; }
fail() { printf '  FAIL %s\n' "$*" >&2; exit 1; }
as()   { local who="$1"; shift; SOPS_AGE_KEY_FILE="$T/$who.txt" "$@"; }
as_ssh() { env -u SOPS_AGE_KEY_FILE SOPS_AGE_SSH_PRIVATE_KEY_FILE="$T/carol" "$@"; }

echo "== versions"
{ sops --version | head -n1 | grep -q "sops ${SOPS_VERSION:-3.10.2}"; } || fail "sops $(sops --version | head -n1 | awk '{print $2}')"; ok "sops $(sops --version | head -n1 | awk '{print $2}')"
{ [ "$(age --version)" = "v1.2.1" ]; } || fail "age $(age --version)"; ok "age $(age --version)"

echo "== keys"
for p in alice bob mallory; do age-keygen -o "$T/$p.txt" 2>/dev/null; done
ssh-keygen -q -t ed25519 -N '' -C carol@test -f "$T/carol"
A="$(age-keygen -y "$T/alice.txt")"; B="$(age-keygen -y "$T/bob.txt")"
ok "generated alice, bob, mallory (age) + carol (ssh-ed25519)"

echo "== recipients"
for e in dev staging prod; do scripts/recipients.sh add "$e" "$A" alice 2>/dev/null; done
scripts/recipients.sh add dev "$B" bob 2>/dev/null
scripts/recipients.sh add dev "$T/carol.pub" carol 2>/dev/null
{ grep -q "secrets/prod/" .sops.yaml; } || fail ".sops.yaml generated with per-env rules"; ok ".sops.yaml generated with per-env rules"
if scripts/recipients.sh add dev "$(grep AGE-SECRET "$T/alice.txt")" 2>/dev/null; then fail "accepted a private key"; else ok "rejects private key as recipient"; fi
if scripts/recipients.sh add dev "age1notakey" 2>/dev/null; then fail "accepted garbage"; else ok "rejects invalid recipient"; fi

echo "== secrets"
for e in dev prod; do as alice scripts/secrets.sh new "$e" 2>/dev/null; done
{ grep -q '^sops_version=' secrets/dev/app.enc.env && ! grep -q CHANGE_ME secrets/dev/app.enc.env; } || fail "dev secrets encrypted at rest"; ok "dev secrets encrypted at rest"
{ as alice scripts/secrets.sh view dev | grep -q '^API_TOKEN=CHANGE_ME'; } || fail "alice decrypts dev"; ok "alice decrypts dev"
{ as bob   scripts/secrets.sh view dev | grep -q '^API_TOKEN=CHANGE_ME'; } || fail "bob decrypts dev"; ok "bob decrypts dev"
{ as_ssh   scripts/secrets.sh view dev | grep -q '^API_TOKEN=CHANGE_ME'; } || fail "carol decrypts dev with SSH key"; ok "carol decrypts dev with SSH key"
{ as alice scripts/secrets.sh view prod >/dev/null; } || fail "alice decrypts prod"; ok "alice decrypts prod"
if as bob scripts/secrets.sh view prod >/dev/null 2>&1; then fail "bob read prod"; else ok "bob CANNOT decrypt prod"; fi
if as mallory scripts/secrets.sh view dev >/dev/null 2>&1; then fail "mallory read dev"; else ok "mallory CANNOT decrypt dev"; fi
out="$(as alice scripts/secrets.sh exec dev 'echo "token=$API_TOKEN"')"
{ [ "$out" = "token=CHANGE_ME" ]; } || fail "exec injects env vars"; ok "exec injects env vars"
EDITOR="sed -i.bak -e s/^API_TOKEN=.*/API_TOKEN=s3cr3t/" as alice sops edit secrets/dev/app.enc.env
rm -f secrets/dev/*.bak
{ as bob scripts/secrets.sh view dev | grep -q '^API_TOKEN=s3cr3t'; } || fail "non-interactive edit round-trips"; ok "non-interactive edit round-trips"

echo "== ssh keys"
ssh-keygen -q -t ed25519 -N '' -C deploy -f "$T/deploy"
as alice scripts/secrets.sh ssh-add dev deploy "$T/deploy" 2>/dev/null
{ grep -q '"sops"' secrets/dev/ssh/deploy.sops && ! grep -q 'PRIVATE KEY' secrets/dev/ssh/deploy.sops; } || fail "ssh key encrypted at rest"; ok "ssh key encrypted at rest"
as bob scripts/secrets.sh ssh-export dev deploy "$T/out_key" 2>/dev/null
{ cmp -s "$T/deploy" "$T/out_key"; } || fail "ssh key round-trips byte-identical"; ok "ssh key round-trips byte-identical"
{ [ "$(ls -l "$T/out_key" | cut -c1-10)" = "-rw-------" ]; } || fail "exported key is mode 600"; ok "exported key is mode 600"
if as bob scripts/secrets.sh ssh-export dev deploy "$W/leak" 2>/dev/null; then fail "exported into repo"; else ok "refuses to export plaintext key into repo"; fi
if command -v ssh-agent >/dev/null; then
  # Private agent on a short socket path. macOS $TMPDIR is long, and OpenSSH 10.1+
  # defaults to $HOME/.ssh/agent/..., which overflows the 104-byte sun_path limit.
  # Never fall back to the caller's own agent (SSH_AUTH_SOCK inherited from the session).
  unset SSH_AUTH_SOCK SSH_AGENT_PID
  AGENT_DIR="$(mktemp -d /tmp/sat-agent.XXXXXX)"
  eval "$(ssh-agent -s -a "$AGENT_DIR/s")" >/dev/null
  { [ "${SSH_AUTH_SOCK:-}" = "$AGENT_DIR/s" ] && [ -S "$SSH_AUTH_SOCK" ]; } || fail "private ssh-agent started"
  as bob scripts/secrets.sh ssh-load dev deploy 60 2>/dev/null
{   ssh-add -l | grep -q deploy; } || fail "ssh-load puts key in agent"; ok "ssh-load puts key in agent"
fi

echo "== guard rails"
{ scripts/check-secrets.sh secrets/dev/app.enc.env secrets/dev/ssh/deploy.sops 2>/dev/null; } || fail "encrypted files pass check"; ok "encrypted files pass check"
printf 'API_TOKEN=oops\n' > secrets/dev/leak.env
if scripts/check-secrets.sh secrets/dev/leak.env 2>/dev/null; then fail "plaintext passed"; else ok "plaintext under secrets/ blocked"; fi
cp "$T/alice.txt" notes.txt
if scripts/check-secrets.sh notes.txt 2>/dev/null; then fail "age key passed"; else ok "age private key anywhere blocked"; fi
cp "$T/deploy" notes.txt
if scripts/check-secrets.sh notes.txt 2>/dev/null; then fail "ssh key passed"; else ok "ssh private key anywhere blocked"; fi
rm -f secrets/dev/leak.env notes.txt

echo "== revocation"
scripts/recipients.sh remove dev bob 2>/dev/null
as alice scripts/recipients.sh updatekeys dev 2>/dev/null
as alice scripts/secrets.sh rotate dev 2>/dev/null
if as bob scripts/secrets.sh view dev >/dev/null 2>&1; then fail "bob still reads dev"; else ok "bob revoked from dev"; fi
{ as alice scripts/secrets.sh view dev | grep -q s3cr3t; } || fail "alice still reads dev after rotate"; ok "alice still reads dev after rotate"
{ as_ssh scripts/secrets.sh view dev >/dev/null; } || fail "carol still reads dev after rotate"; ok "carol still reads dev after rotate"

echo "== textconv"
scripts/sops-textconv.sh secrets/dev/app.enc.env >/dev/null && \
{   SOPS_AGE_KEY_FILE="$T/alice.txt" scripts/sops-textconv.sh secrets/dev/app.enc.env | grep -q s3cr3t; } || fail "git diff driver decrypts"; ok "git diff driver decrypts"

echo
echo "ALL $pass CHECKS PASSED"
