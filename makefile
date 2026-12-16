# recipes use bash for pipefail support (ubuntu's default sh is dash)
SHELL := /bin/bash

.DEFAULT_GOAL := help

IMAGE?=truenas-standby-aware-smart-check
GIT_COMMIT?=$(shell git rev-parse --short HEAD 2>/dev/null || echo unknown)
# falls back to dev when there is no tag yet (the || must wrap git, not sed, or it never fires)
GIT_VERSION?=$(shell (git describe --tags --dirty 2>/dev/null || echo dev) | sed 's/-\([0-9]*\)-g/+\1@g/')

# dev tools live in .tools/bin (gitignored) at the versions pinned here, the single source of truth for make and CI: shellcheck, typos and zizmor
# are static binaries from their github releases, yamllint is pip installed into a repo-local venv, markdownlint-cli2 is npm installed into a
# repo-local prefix, and actionlint is built with go from katbyte/actionlint, the fork the other repos use. all rebuild when this makefile changes.
TOOLS_BIN?=.tools/bin
ACTIONLINT_VERSION=v1.7.13
MARKDOWNLINT_CLI2_VERSION=0.23.2
SHELLCHECK_VERSION=v0.11.0
TYPOS_VERSION=v1.50.1
YAMLLINT_VERSION=1.38.0
ZIZMOR_VERSION=v1.30.1
ACTIONLINT=$(TOOLS_BIN)/actionlint
MARKDOWNLINT=$(TOOLS_BIN)/markdownlint-cli2
SHELLCHECK=$(TOOLS_BIN)/shellcheck
TYPOS=$(TOOLS_BIN)/typos
YAMLLINT=$(TOOLS_BIN)/yamllint
ZIZMOR=$(TOOLS_BIN)/zizmor

$(ACTIONLINT): makefile
	@command -v go >/dev/null || (echo "go is required to build actionlint" && exit 1)
	@echo "==> building actionlint $(ACTIONLINT_VERSION)..."
	@mkdir -p $(TOOLS_BIN)
	@GOBIN=$(abspath $(TOOLS_BIN)) GOFLAGS=-mod=mod go install github.com/katbyte/actionlint/cmd/actionlint@$(ACTIONLINT_VERSION)

$(SHELLCHECK): makefile
	@echo "==> downloading shellcheck $(SHELLCHECK_VERSION)..."
	@mkdir -p $(TOOLS_BIN)
	@os=$$(uname | tr 'A-Z' 'a-z'); arch=$$(uname -m); [ "$$arch" = "arm64" ] && arch=aarch64; curl -sSfL "https://github.com/koalaman/shellcheck/releases/download/$(SHELLCHECK_VERSION)/shellcheck-$(SHELLCHECK_VERSION).$$os.$$arch.tar.xz" | tar -xJ -O shellcheck-$(SHELLCHECK_VERSION)/shellcheck > $@ && chmod +x $@

$(YAMLLINT): makefile
	@command -v python3 >/dev/null || (echo "python3 is required to install yamllint (macOS: xcode CLT; Debian/Ubuntu: apt install python3-venv)" && exit 1)
	@echo "==> installing yamllint $(YAMLLINT_VERSION) into $(TOOLS_BIN)/../venv..."
	@mkdir -p $(TOOLS_BIN)
	@python3 -m venv $(TOOLS_BIN)/../venv && $(TOOLS_BIN)/../venv/bin/pip install -q yamllint==$(YAMLLINT_VERSION) && ln -sf ../venv/bin/yamllint $@

$(ZIZMOR): makefile
	@echo "==> downloading zizmor $(ZIZMOR_VERSION)..."
	@mkdir -p $(TOOLS_BIN)
	@case "$$(uname)" in Darwin) target=apple-darwin;; *) target=unknown-linux-gnu;; esac; arch=$$(uname -m); [ "$$arch" = "arm64" ] && arch=aarch64; curl -sSfL "https://github.com/zizmorcore/zizmor/releases/download/$(ZIZMOR_VERSION)/zizmor-$$arch-$$target.tar.gz" | tar -xz -O zizmor > $@ && chmod +x $@

$(TYPOS): makefile
	@echo "==> downloading typos $(TYPOS_VERSION)..."
	@mkdir -p $(TOOLS_BIN)
	@case "$$(uname)" in Darwin) target=apple-darwin;; *) target=unknown-linux-musl;; esac; arch=$$(uname -m); [ "$$arch" = "arm64" ] && arch=aarch64; curl -sSfL "https://github.com/crate-ci/typos/releases/download/$(TYPOS_VERSION)/typos-$(TYPOS_VERSION)-$$arch-$$target.tar.gz" | tar -xz -O ./typos > $@ && chmod +x $@

$(MARKDOWNLINT): makefile
	@command -v npm >/dev/null || (echo "npm is required to install markdownlint-cli2 (macOS: brew install node; Debian/Ubuntu: apt install npm)" && exit 1)
	@echo "==> installing markdownlint-cli2 $(MARKDOWNLINT_CLI2_VERSION) into $(TOOLS_BIN)/../npm..."
	@mkdir -p $(TOOLS_BIN)
	@npm install --silent --no-audit --no-fund --prefix $(TOOLS_BIN)/../npm markdownlint-cli2@$(MARKDOWNLINT_CLI2_VERSION) && ln -sf ../npm/node_modules/.bin/markdownlint-cli2 $@

help: ## Show this help
	@awk 'BEGIN {FS = ":.*##"; printf "Usage: make \033[36m<target>\033[0m\n"} /^[a-zA-Z0-9_-]+:.*?##/ { printf "  \033[36m%-24s\033[0m%s\n", $$1, $$2 } /^##@/ { printf "\n\033[1m%s\033[0m\n", substr($$0, 5) }' $(MAKEFILE_LIST)

##@ Build
# the base image comes from Google's mirror of Docker Hub, and from Docker Hub itself when the mirror gives nothing, as the build workflow does it
docker: ## Build the container image with version info from git
	@echo "==> building docker image..."
	docker build --build-arg VERSION=$(GIT_VERSION) --build-arg COMMIT=$(GIT_COMMIT) -t $(IMAGE) . || docker build --build-arg REGISTRY=docker.io/library --build-arg VERSION=$(GIT_VERSION) --build-arg COMMIT=$(GIT_COMMIT) -t $(IMAGE) .

tools: $(ACTIONLINT) $(MARKDOWNLINT) $(SHELLCHECK) $(TYPOS) $(YAMLLINT) $(ZIZMOR) ## Install all pinned dev tools into .tools/bin

##@ Testing
# the tests run the image the way the compose file does, against a stand-in NAS holding iX's real file for each release in tests/releases.txt.
# they need docker and the network, and no TrueNAS
test: docker ## Build the image and run it against every TrueNAS release in tests/releases.txt
	@echo "==> testing against every release in tests/releases.txt..."
	@tests/test-every-release.sh $(IMAGE)

# what iX are working on now: red here means the next TrueNAS will need a change, or a release is out that tests/releases.txt does not list
UPSTREAM_REFS?=master stable/27
test-upstream: docker ## Run the image against iX's development branches, and check no release is missing from tests/releases.txt
	@echo "==> testing against $(UPSTREAM_REFS)..."
	@tests/test-every-release.sh $(IMAGE) $(UPSTREAM_REFS)
	@tests/find-untested-releases.sh

##@ Linting
# markdown checked by markdownlint: every .md the repo owns
MARKDOWN_INPUTS='*.md' '.github/**/*.md'

actionlint: $(ACTIONLINT) $(SHELLCHECK) ## Check GitHub workflows with actionlint (incl. shellcheck on run blocks)
	@echo "==> Checking workflows with actionlint..."
	@$(ACTIONLINT) -shellcheck=$(SHELLCHECK)

yamllint: $(YAMLLINT) ## Check YAML files with yamllint (config in .yamllint.yml)
	@echo "==> Checking YAML files with yamllint..."
	@$(YAMLLINT) -s .

shellcheck: $(SHELLCHECK) ## Check shell scripts with shellcheck
	@echo "==> Checking shell scripts with shellcheck..."
	@$(SHELLCHECK) *.sh tests/*.sh

zizmor: $(ZIZMOR) ## Audit GitHub workflows for security issues with zizmor
	@echo "==> Auditing workflows with zizmor..."
	@$(ZIZMOR) .

typos: $(TYPOS) ## Check spelling in code and docs with typos (config in .typos.toml)
	@echo "==> Checking spelling with typos..."
	@$(TYPOS) || (echo; echo "Spelling errors found. Fix them with 'make typos-fix', or add false positives (names, API words) to .typos.toml."; exit 1)

typos-fix: $(TYPOS) ## Fix spelling errors found by typos
	@$(TYPOS) --write-changes

markdownlint: $(MARKDOWNLINT) ## Check the repo's markdown with markdownlint (config in .markdownlint.yml)
	@echo "==> Checking markdown with markdownlint..."
	@$(MARKDOWNLINT) $(MARKDOWN_INPUTS)

check-all: test actionlint zizmor yamllint shellcheck typos markdownlint ## Run the tests and all linters

.PHONY: help docker tools test test-upstream actionlint yamllint shellcheck zizmor typos typos-fix markdownlint check-all
