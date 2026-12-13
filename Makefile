SHELL := /bin/bash

.DEFAULT_GOAL := help

BATS ?= tests/bats/bats-core/bin/bats
SHELLCHECK ?= shellcheck
SUDO ?= $(if $(filter 0,$(shell id -u)),,sudo)

.PHONY: help \
	lint \
	shellcheck-install \
	test \
	t \
	bats-init \
	fix-scripts \
	pre-commit-install \
	pre-commit-run

help: ## Show available targets
	@bash ./scripts/unix/make-help.sh $(MAKEFILE_LIST)

lint: shellcheck-install ## Run shellcheck on the scripts and bats tests
	$(SHELLCHECK) scripts/*/*.sh tests/*.bats

shellcheck-install: ## Install shellcheck unless available (apt-get on Ubuntu/WSL, dnf on Fedora)
	@command -v $(SHELLCHECK) > /dev/null || { \
		if command -v apt-get > /dev/null; then $(SUDO) apt-get update -qq && $(SUDO) apt-get install -y -qq shellcheck; \
		elif command -v dnf > /dev/null; then $(SUDO) dnf install -y -q ShellCheck; \
		else echo "ERROR: shellcheck is missing and neither apt-get nor dnf is available, install it manually" >&2; exit 1; fi; \
	}

test: bats-init ## Run the bats tests in ./tests
	$(BATS) --print-output-on-failure tests

t: ## Alias for test command
	$(MAKE) test

# The bats submodules are `update = none` in .gitmodules, so recursive submodule updates in
# repositories using this one as a submodule skip them. --checkout overrides that here.
bats-init: ## Check out the bats engine and helper submodules (./tests/bats)
	git submodule update --init --checkout tests/bats

fix-scripts: ## Fix .sh and .py scripts new line endings and missing +x permissions
	bash ./scripts/unix/perms.sh --use-cwd --skip tests/bats

pre-commit-install: ## (Re)installs pre-commit hooks defined in the .pre-commit-config.yaml
	pre-commit uninstall 2>/dev/null || true
	pre-commit install --install-hooks

pre-commit-run: ## Run pre-commit against all files in the current repository no matter their git status is and whether they are staged or not
	$(MAKE) fix-scripts
	pre-commit run --all-files
