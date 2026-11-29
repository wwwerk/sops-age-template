# sops-age-template

A Git repository template for **reproducible local and remote dev environments**.
Team members can safely share a project's API tokens, SSH keys and other secrets
through Git, encrypted with **[SOPS](https://github.com/getsops/sops) + [age](https://github.com/FiloSottile/age)**.

| Tool | Pinned version | Built with | Why pinned |
|------|----------------|-----------|------------|
| sops | **v3.10.2** | Go 1.24.2 | Last Go toolchain line that still supports **macOS 11 Big Sur** |
| age  | **v1.2.1**  | Go 1.23.4 | Same reason |

> [!IMPORTANT]
> Go 1.25 dropped support for macOS 11, and newer sops/age releases are built with
> newer Go. **Don't bump the versions in `tools.lock`** unless every teammate is on macOS 12 or later.

---

## Contents

- [Features](#features)
- [Repository layout](#repository-layout)
- [Requirements](#requirements)
- [Quick start](#quick-start)
- [How it works](#how-it-works)
- [Day-to-day usage](#day-to-day-usage)
- [Managing access](#managing-access)
- [Sharing SSH keys](#sharing-ssh-keys)
- [direnv integration](#direnv-integration)
- [Remote dev env (Docker Compose)](#remote-dev-env-docker-compose)
- [macOS 11 Big Sur notes](#macos-11-big-sur-notes)
- [Security model and guard rails](#security-model-and-guard-rails)
- [Troubleshooting](#troubleshooting)
- [Command reference](#command-reference)

---

## Features

- **Pinned and verified tools.** `make install` downloads the official sops and age release
  binaries for your OS and CPU (linux/darwin × amd64/arm64), checks each **SHA256** against
  `tools.lock`, and installs them into the repo (`.tools/<os>-<arch>/bin`). No sudo needed.
- **Separate environments.** `dev`, `staging` and `prod` each have their own recipient list,
  so a developer can have dev access without prod access.
- **age or SSH keys.** Recipients can be native age keys (`age1…`) or existing
  `ssh-ed25519` public keys.
- **One source of truth.** `keys/recipients/<env>.txt` lists public keys. `.sops.yaml`
  is generated from those files.
- **direnv.** When you `cd` into the repo, the pinned tools go on your `PATH` and
  your environment's secrets load as environment variables.
- **Makefile.** Every task is one `make` target and works with macOS's GNU make 3.81.
- **Docker Compose dev env.** It uses the same pinned tools and the same checksums. Your age key
  is mounted as a compose *secret*, never baked into the image.
- **Guard rails.** A pre-commit hook blocks plaintext under `secrets/` and any age or SSH
  private key anywhere in the repo. Optionally, `git diff` shows decrypted changes.
- **Self-test.** `make test` runs 28 end-to-end checks with throwaway keys.
  CI runs it on every push and pull request across linux/darwin × amd64/arm64. The macOS jobs use
  bash 3.2 and make 3.81, the same versions macOS 11 has.

## Repository layout

```text
.
├── .github/workflows/test.yml # CI: make test on linux/darwin × amd64/arm64
├── .envrc                    # direnv: pinned tools on PATH + decrypted secrets as env vars
├── .githooks/pre-commit      # blocks plaintext secrets (enabled by `make hooks`)
├── .gitattributes            # sops diff driver for secrets/
├── .gitignore                # ignores .tools/, private keys, plaintext
├── .sops.yaml                # GENERATED from keys/recipients/*.txt (do not edit)
├── Makefile                  # every workflow; run `make help`
├── compose.yaml              # Docker Compose dev environment
├── docker/
│   ├── Dockerfile            # Debian slim + pinned sops/age (checksum-verified)
│   └── entrypoint.sh
├── keys/recipients/
│   ├── dev.txt               # PUBLIC keys allowed to decrypt secrets/dev/
│   ├── staging.txt
│   └── prod.txt
├── secrets/
│   ├── dev/app.enc.env       # encrypted dotenv (created by `make new ENV=dev`)
│   ├── dev/ssh/<name>.sops   # encrypted SSH private keys
│   ├── staging/…
│   └── prod/…
├── scripts/                  # bash 3.2-compatible implementation
│   ├── lib.sh                # shared helpers
│   ├── install-tools.sh      # download + verify + install sops/age
│   ├── keygen.sh             # create your age identity
│   ├── recipients.sh         # add/remove/list recipients, render .sops.yaml, updatekeys
│   ├── secrets.sh            # new/edit/view/exec/rotate, ssh-add/ssh-load/ssh-export
│   ├── check-secrets.sh      # plaintext-secret scanner (pre-commit)
│   └── sops-textconv.sh      # decrypted `git diff`
├── templates/app.env.example # non-secret starting point for new env files
├── tests/selftest.sh         # hermetic end-to-end test
├── tools.lock                # pinned versions + SHA256 per platform
├── README.md                 # this file
└── Obsidian.README.md        # the full procedure as an Obsidian note
```

## Requirements

| | Linux (Debian/Ubuntu/WSL2) | macOS 11+ |
|---|---|---|
| bash, curl, tar, git | preinstalled (git required) | preinstalled |
| make | `sudo apt install make` | `xcode-select --install` |
| direnv *(optional)* | `sudo apt install direnv` | `brew install direnv` or [binary release](https://github.com/direnv/direnv/releases) |
| Docker + Compose v2 *(remote env only)* | `sudo apt install docker.io docker-compose-v2` | Docker Desktop (pick a version that supports Big Sur) |
| ssh-keygen / ssh-agent | `openssh-client` | preinstalled |

You **don't** need Go. The upstream release binaries are already built with the pinned Go versions.

## Quick start

### A. You're creating a new project from this template

```bash
# 1. Create a repo from this template (GitHub "Use this template") or copy it.
git clone <your-new-repo-url> myproject && cd myproject

# 2. Install tools, enable hooks, create your personal age key
make bootstrap
#   prints:  age1qyqszqgpqyqszqgpqyqszqgpqyqszqgpqyqszqgpqyqszqgpqyqs...

# 3. Give yourself access to each environment
make add-recipient ENV=dev     KEY=age1... LABEL=you-laptop
make add-recipient ENV=staging KEY=age1... LABEL=you-laptop
make add-recipient ENV=prod    KEY=age1... LABEL=you-laptop

# 4. Create the encrypted secrets files and fill in real values
make new  ENV=dev
make edit ENV=dev          # opens $EDITOR on decrypted content, re-encrypts on save

# 5. Commit. Only ciphertext and public keys are in Git.
git add -A && git commit -m "Initialize encrypted secrets"
```

### B. You're joining an existing project

```bash
git clone <repo-url> && cd <repo>
make bootstrap             # installs tools, hooks, creates your key, prints age1... pubkey
```

Send the printed `age1…` **public** key to a teammate who already has access. They run:

```bash
make add-recipient ENV=dev KEY=age1yourkey... LABEL=yourname
git commit -am "Grant yourname dev access" && git push
```

Then `git pull`, and `make view ENV=dev` works for you.

## How it works

```mermaid
flowchart LR
    subgraph Dev["Each developer"]
      K["~/.config/sops/age/keys.txt<br/>(PRIVATE, never committed)"]
    end
    subgraph Repo["Git repository"]
      R["keys/recipients/env.txt<br/>(PUBLIC keys)"] -->|make sops-config| S[".sops.yaml<br/>(generated)"]
      S --> E["secrets/env/*.enc.env, *.sops<br/>(ciphertext)"]
    end
    K -->|decrypt| E
    E -->|direnv / make exec| P["Process env vars<br/>(plaintext only in memory)"]
```

1. Each person (or machine) has one **age identity** (private key). Its **recipient**
   (public key) goes into `keys/recipients/<env>.txt` for each environment they need.
2. `make sops-config` turns those files into `.sops.yaml` creation rules, one rule per
   `secrets/<env>/` path.
3. sops encrypts each value with a random **data key**, and encrypts that data key to every
   recipient of the environment. Keys stay readable and values are encrypted, so diffs stay meaningful.
4. Anyone whose private key matches a recipient can decrypt. Nobody else can.

## Day-to-day usage

```bash
make view ENV=dev                         # print decrypted dotenv
make edit ENV=dev                         # edit in $EDITOR
make exec ENV=dev CMD="npm start"         # run with secrets as env vars (no files written)
make exec ENV=dev CMD='echo $$API_TOKEN'  # in CMD, write $$VAR (make turns $$ into $)
make exec ENV=staging CMD="./deploy.sh"
```

Add more secret files under `secrets/<env>/`. Any format sops supports works: `.yaml`, `.json`,
`.env`, `.ini`, or binary. They pick up the right recipients automatically:

```bash
sops edit secrets/dev/service-account.json      # new or existing file
```

## Managing access

| Task | Command |
|------|---------|
| List who has access | `make recipients` |
| Grant (age key) | `make add-recipient ENV=dev KEY=age1... LABEL=alice` |
| Grant (SSH key) | `make add-recipient ENV=dev KEY=~/.ssh/id_ed25519.pub LABEL=alice` |
| Revoke | `make remove-recipient ENV=dev KEY=alice` |
| Re-encrypt after a manual change to `keys/recipients/` | `make updatekeys` |
| Rotate data keys | `make rotate ENV=prod` |
| Check your own access | `make doctor` |

`add-recipient` validates the key with `age` (and refuses private keys), appends it,
regenerates `.sops.yaml`, and runs `sops updatekeys` on that environment's files.

> [!WARNING]
> **Revoking access doesn't erase what someone has already seen.** `remove-recipient`
> removes the key, re-encrypts, and rotates the sops data key. You still have to
> **change the real credentials** (API tokens, passwords, SSH keys) at their source.
> Old ciphertext also stays in Git history.

**Adding a new environment** (e.g. `qa`): create `keys/recipients/qa.txt` and the
`secrets/qa/` directory, then run `make add-recipient ENV=qa KEY=...`.

## Sharing SSH keys

SSH private keys (deploy keys, bastion keys, and so on) are stored as sops *binary* files:

```bash
make ssh-add    ENV=dev NAME=deploy FILE=~/.ssh/deploy_ed25519   # encrypt -> secrets/dev/ssh/deploy.sops (+ .pub)
make ssh-load   ENV=dev NAME=deploy LIFETIME=8h                  # decrypt straight into ssh-agent (never on disk)
make ssh-export ENV=dev NAME=deploy FILE=/tmp/deploy_key         # write to a file (mode 600, refused inside repo)
```

Prefer `ssh-load`. The key goes from sops through a pipe into `ssh-add -`, and the
optional lifetime makes the agent forget it automatically.

## direnv integration

```bash
direnv allow            # once per clone (and again after .envrc changes)
cd .                    # -> "direnv: loaded secrets for APP_ENV=dev"
echo "$API_TOKEN"
```

- Puts `.tools/<os>-<arch>/bin` first on `PATH`, so `sops` and `age` are always the pinned versions.
- Decrypts `secrets/$APP_ENV/app.enc.env` into your shell. `APP_ENV` defaults to `dev`.
- Reloads when the secrets file changes.
- Per-developer overrides go in **`.envrc.local`** (gitignored), e.g. `export APP_ENV=staging`.

Hook direnv into your shell if you haven't: `eval "$(direnv hook bash)"` in `~/.bashrc`
(or `direnv hook zsh` in `~/.zshrc`, since zsh is the default shell on Big Sur).

## Remote dev env (Docker Compose)

The container image installs the same pinned versions with the same checksum-verified
installer and `tools.lock`. The repo is bind-mounted at `/workspace`. Your age key is
mounted read-only at `/run/secrets/age_key` as a Compose secret. It is **never copied into the image**.

```bash
make dev-up                              # build + start (uses AGE_KEY_FILE, defaults to ~/.config/sops/age/keys.txt)
make dev-shell                           # bash inside the container
make dev-exec ENV=dev CMD="env | sort"   # run a command with secrets loaded
make dev-down
```

The container user's UID and GID match yours, so bind-mounted files, including the 600-mode key, stay readable.

### Caveats

- **Use the `make dev-*` targets, not raw `docker compose`.** `compose.yaml` requires
  `AGE_KEY_FILE` and fails without it:
  `required variable AGE_KEY_FILE is missing a value`. The make targets set it for you
  (plus `HOST_UID`, `HOST_GID` and `APP_ENV`). For other Compose commands, set it yourself:
  ```bash
  AGE_KEY_FILE=~/.config/sops/age/keys.txt docker compose ps
  AGE_KEY_FILE=~/.config/sops/age/keys.txt docker compose logs -f
  ```
- **Run `direnv allow` once inside the container.** The first `make dev-shell` prints
  `direnv: error /workspace/.envrc is blocked`. Run `direnv allow` inside the container. The decision is
  kept in the `direnv-allow` named volume, so it survives `dev-down`/`dev-up`. You'll need to
  allow it again whenever `.envrc` changes.
- **On a Linux host, the container may use the repo's binaries instead of the image's.** The repo is bind-mounted, so
  `.tools/linux-<arch>/bin` from your host (if you ran `make install`) goes ahead of the image's
  `/usr/local/bin` when scripts and direnv build `PATH`. Both copies are the same
  checksum-verified versions from `tools.lock`, so the behavior is identical. `make doctor` inside
  the container shows which path is used. On a macOS host, `.tools/darwin-*` doesn't match,
  so the image's binaries are used.
- **The direnv hook only loads in an interactive shell.** Piping commands into `make dev-shell` gives a
  non-interactive shell, and Debian's `.bashrc` skips the hook. For scripted use, run
  `make dev-exec ENV=… CMD="…"` instead.

### Running on a remote host

Bind mounts and Compose secrets are resolved **on the machine running the Docker daemon**.
For a remote VM or server, the recommended flow is:

1. `ssh you@devbox`, then `git clone` the repo on the remote host.
2. `make bootstrap` on the remote host. This creates a **host-specific age key**.
3. A teammate with access runs `make add-recipient ENV=dev KEY=age1<devbox key> LABEL=devbox`,
   then commits and pushes.
4. On the remote host: `git pull && make dev-up && make dev-shell`.

Each remote box gets its own revocable identity, scoped to `dev` only. Your personal
private key never leaves your laptop. To retire the box, run `make remove-recipient ENV=dev KEY=devbox`.

> Pointing `DOCKER_HOST=ssh://…` at a remote daemon also works, but then
> `AGE_KEY_FILE` and the repo path must exist **on the remote host**.

## macOS 11 Big Sur notes

- **Default key location differs.** On macOS, sops looks for keys in
  `~/Library/Application Support/sops/age/keys.txt` by default. This template always uses
  `~/.config/sops/age/keys.txt` and sets `SOPS_AGE_KEY_FILE`, so Linux and macOS behave the same.
  If you run raw `sops` outside direnv/make, run
  `export SOPS_AGE_KEY_FILE=~/.config/sops/age/keys.txt` first.
- **bash 3.2 and make 3.81.** All scripts and the Makefile are written for the versions that ship with macOS.
- **Gatekeeper.** Binaries downloaded by `curl` aren't quarantined. If you download them
  through a browser, run `xattr -d com.apple.quarantine .tools/darwin-*/bin/*`.
- **Apple Silicon.** Big Sur on M1 gets the native `darwin/arm64` binaries automatically.

## Security model and guard rails

| Threat | Mitigation |
|--------|------------|
| Plaintext committed by mistake | `pre-commit` hook (`make hooks`) blocks unencrypted files in `secrets/` and any age or SSH private key anywhere. `make check` scans the whole tree. |
| Tampered or substituted binaries | SHA256 pinned per platform in `tools.lock`. Install aborts on mismatch. The sops sums match upstream's `checksums.txt`. |
| Over-broad access | Separate recipient lists per environment. |
| Departing team member | `make remove-recipient` (rotates data key), then rotate the real credentials. |
| Secrets left on disk | `make exec`, direnv and `ssh-load` keep plaintext in memory or pipes only. `ssh-export` refuses to write inside the repo. `.gitignore` covers common plaintext patterns. |
| Lost private key | Back up `keys.txt` in a password manager. Keep at least two recipients per environment. |

**Never commit** `~/.config/sops/age/keys.txt` or any file starting with `AGE-SECRET-KEY-1`.

## Troubleshooting

| Symptom | Fix |
|---------|-----|
| `no matching creation rules found` | The environment has no recipients yet: `make add-recipient ENV=… KEY=…` |
| `Failed to get the data key required to decrypt` | Your key isn't a recipient yet. Ask a teammate to add you and push, then `git pull`. |
| `failed to open SOPS_AGE_KEY_FILE file` | `SOPS_AGE_KEY_FILE` points at a missing file. Unset it or run `make keygen`. |
| SSH-key recipients can't decrypt | Set `SOPS_AGE_SSH_PRIVATE_KEY_FILE=~/.ssh/id_ed25519`. The key must not be passphrase-protected, so use a dedicated key or a native age key. |
| `sops: command not found` | `make install` and `direnv allow` (or use the `make` targets). |
| Wrong sops version used | Run `make doctor` and check that `.tools/<os>-<arch>/bin` is first on `PATH`. |
| `required variable AGE_KEY_FILE is missing a value` | You ran `docker compose` directly. Use the `make dev-*` targets or prefix with `AGE_KEY_FILE=…`. |
| `direnv: error /workspace/.envrc is blocked` (in container) | Run `direnv allow` inside `make dev-shell` once. It persists in the `direnv-allow` volume. |
| `checksum MISMATCH` | **Stop.** Don't bypass the check. Re-run `make tools-verify` and investigate. |

## Command reference

Run `make help` for the live list.

| Target | Description |
|--------|-------------|
| `bootstrap` | install + hooks + keygen |
| `install` / `tools-verify` | Install or force-reinstall the pinned sops/age |
| `doctor` | Versions, key location, per-env access |
| `keygen` / `pubkey` | Create your age key / print your public key |
| `hooks` | Enable the pre-commit guard and decrypted diffs |
| `recipients` / `sops-config` | List recipients / regenerate `.sops.yaml` |
| `add-recipient` / `remove-recipient` | Grant / revoke access (`ENV`, `KEY`, `LABEL`) |
| `updatekeys` | Re-encrypt to current recipients |
| `new` / `edit` / `view` / `exec` / `rotate` | Secret file operations (`ENV`, `FILE`, `CMD`) |
| `ssh-add` / `ssh-load` / `ssh-export` | SSH key sharing (`ENV`, `NAME`, `FILE`, `LIFETIME`) |
| `check` / `test` | Plaintext scan / end-to-end self-test |
| `dev-build` / `dev-up` / `dev-shell` / `dev-exec` / `dev-down` | Docker Compose dev env |

See **[Obsidian.README.md](Obsidian.README.md)** for the full step-by-step procedure,
including how this template was built and verified.
