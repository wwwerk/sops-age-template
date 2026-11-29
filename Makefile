# sops + age secrets template. Run `make help`.
# Compatible with GNU make 3.81 (macOS 11 default) and newer.

SHELL := /bin/bash
.DEFAULT_GOAL := help

ENV  ?= dev
NAME ?=
KEY  ?=
LABEL ?=
FILE ?=
CMD  ?=
export CMD
LIFETIME ?=
AGE_KEY_FILE ?= $(or $(SOPS_AGE_KEY_FILE),$(HOME)/.config/sops/age/keys.txt)
ifneq ($(wildcard $(AGE_KEY_FILE)),)
export SOPS_AGE_KEY_FILE := $(AGE_KEY_FILE)
endif

S := scripts
COMPOSE ?= docker compose
COMPOSE_ENV = AGE_KEY_FILE="$(AGE_KEY_FILE)" HOST_UID="$$(id -u)" HOST_GID="$$(id -g)" APP_ENV="$(ENV)"

.PHONY: help bootstrap install tools-verify doctor keygen pubkey hooks \
        recipients sops-config add-recipient remove-recipient updatekeys \
        new edit view exec rotate ssh-add ssh-load ssh-export check test \
        dev-build dev-up dev-shell dev-exec dev-down

help: ## Show this help
	@awk 'BEGIN{FS=":.*## "} /^[a-zA-Z_-]+:.*## /{printf "  \033[36m%-18s\033[0m %s\n",$$1,$$2}' $(MAKEFILE_LIST)
	@echo
	@echo "  Variables: ENV=$(ENV)  KEY=<pubkey|file>  LABEL=  NAME=  FILE=  CMD=  AGE_KEY_FILE=$(AGE_KEY_FILE)"

## ---------- setup ----------
bootstrap: install hooks keygen ## First-time setup: tools + git hooks + your age key
	@echo; echo "Next: send the age1... public key above to a teammate who already has access,"
	@echo "or if this is a brand-new repo: make add-recipient ENV=dev KEY=<your age1...> LABEL=<you>"

install: ## Install pinned sops v3.10.2 + age v1.2.1 into .tools/ (checksum-verified)
	@$(S)/install-tools.sh

tools-verify: ## Force re-download and re-verify the pinned tools
	@$(S)/install-tools.sh --force

doctor: ## Show tool versions, key location, and recipient status
	@source $(S)/lib.sh; \
	 echo "platform     : $$PLATFORM_OS/$$PLATFORM_ARCH"; \
	 echo "sops         : $$(command -v sops) ($$(sops --version 2>/dev/null | head -n1))"; \
	 echo "age          : $$(command -v age) ($$(age --version 2>/dev/null))"; \
	 echo "key file     : $$SOPS_AGE_KEY_FILE $$( [ -f "$$SOPS_AGE_KEY_FILE" ] && echo '(present)' || echo '(MISSING: make keygen)')"; \
	 echo "hooksPath    : $$(git config core.hooksPath || echo 'not set: make hooks')"; \
	 if [ -f "$$SOPS_AGE_KEY_FILE" ]; then pub=$$(age-keygen -y "$$SOPS_AGE_KEY_FILE" 2>/dev/null | head -n1); \
	   for e in $$(list_envs); do \
	     if read_recipients $$e | grep -qxF "$$pub"; then s=yes; else s=no; fi; \
	     echo "access [$$e]$$(printf '%*s' $$((8-$${#e})) '') : $$s"; done; fi

keygen: ## Create your personal age key (if missing) and print the public key
	@$(S)/keygen.sh

pubkey: ## Print your age public key
	@$(S)/keygen.sh --pubkey-only

hooks: ## Enable pre-commit plaintext guard + decrypted git diffs
	@git config core.hooksPath .githooks
	@git config diff.sopsdiffer.textconv scripts/sops-textconv.sh
	@echo "==> git hooks + sops diff driver enabled"

## ---------- recipients (who can decrypt) ----------
recipients: ## List recipients per environment
	@$(S)/recipients.sh list

sops-config: ## Regenerate .sops.yaml from keys/recipients/*.txt
	@$(S)/recipients.sh render

add-recipient: ## Grant access: ENV=dev KEY=age1...|"ssh-ed25519 AAAA..."|file.pub LABEL=alice
	@$(S)/recipients.sh add "$(ENV)" "$(KEY)" "$(LABEL)"
	@$(S)/recipients.sh updatekeys "$(ENV)"

remove-recipient: ## Revoke access: ENV=dev KEY=<substring of key or label>, then rotates
	@$(S)/recipients.sh remove "$(ENV)" "$(KEY)"
	@$(S)/recipients.sh updatekeys "$(ENV)"
	@$(S)/secrets.sh rotate "$(ENV)"

updatekeys: ## Re-encrypt data keys for current recipients (all envs, or ENV=...)
	@$(S)/recipients.sh updatekeys $(if $(filter command line,$(origin ENV)),$(ENV),)

## ---------- secrets ----------
new: ## Create secrets/$(ENV)/app.enc.env from templates/app.env.example
	@$(S)/secrets.sh new "$(ENV)"

edit: ## Edit secrets in $$EDITOR: ENV=dev [FILE=path]
	@$(S)/secrets.sh edit "$(ENV)" $(FILE)

view: ## Print decrypted secrets: ENV=dev [FILE=path]
	@$(S)/secrets.sh view "$(ENV)" $(FILE)

exec: ## Run CMD with secrets as env vars: ENV=dev CMD='./run.sh' (write $$VAR for secret vars)
	@$(S)/secrets.sh exec "$(ENV)" "$$CMD"

rotate: ## Rotate data keys for every file in ENV
	@$(S)/secrets.sh rotate "$(ENV)"

ssh-add: ## Encrypt an SSH private key: ENV=dev NAME=deploy FILE=~/.ssh/deploy_ed25519
	@$(S)/secrets.sh ssh-add "$(ENV)" "$(NAME)" "$(FILE)"

ssh-load: ## Decrypt an SSH key straight into ssh-agent: ENV=dev NAME=deploy [LIFETIME=8h]
	@$(S)/secrets.sh ssh-load "$(ENV)" "$(NAME)" $(LIFETIME)

ssh-export: ## Write an SSH key to FILE (mode 600, outside repo): ENV=dev NAME=deploy FILE=/tmp/k
	@$(S)/secrets.sh ssh-export "$(ENV)" "$(NAME)" "$(FILE)"

check: ## Scan the working tree for plaintext secrets
	@$(S)/check-secrets.sh --all

test: ## Run the hermetic end-to-end self-test (throwaway keys)
	@bash tests/selftest.sh

## ---------- remote / containerized dev env (Docker Compose) ----------
dev-build: ## Build the dev container image
	@$(COMPOSE_ENV) $(COMPOSE) build

dev-up: ## Start the dev container (mounts your age key as a compose secret)
	@test -f "$(AGE_KEY_FILE)" || { echo "ERROR: no age key at $(AGE_KEY_FILE). Run: make keygen"; exit 1; }
	@$(COMPOSE_ENV) $(COMPOSE) up -d --build

dev-shell: ## Open a shell in the dev container
	@$(COMPOSE_ENV) $(COMPOSE) exec dev bash -l

dev-exec: ## Run CMD inside the container with ENV's secrets loaded
	@$(COMPOSE_ENV) $(COMPOSE) exec dev bash scripts/secrets.sh exec "$(ENV)" "$$CMD"

dev-down: ## Stop and remove the dev container
	@$(COMPOSE_ENV) $(COMPOSE) down
