# Contributing to her_on-scripts-dev-env-setup

See:
- https://contributing.md/
- https://contributing.md/generator/
- https://agents.md/
- https://agents.md/#examples

## Purpose

This repository is meant to serve as a common place for small, generic helper scripts shared across repositories. It is not an application, library or CI template repository.

It provides:
- `scripts/git` - git helpers (submodules sync, removal, LFS big files handling, changelog generation etc).
- `scripts/unix` - generic unix helpers (file permissions, line endings, CI log wrappers etc).

Rust specific stuff belongs to [her_on-scripts-dev-rust-env-setup](https://github.com/obyvatelkcx58/her_on-scripts-dev-rust-env-setup), CI templates do not belong here either.

## Repository Scope

- Keep scripts generic, reusable and independent of any particular consuming repository or tech stack.
- Put scripts into folder by their domain (`git`, `unix`); create new folder only when none of the existing ones fits (ie `windows` for `.ps1` scripts).
- One script = one job. Prefer a few small scripts over one big multi-purpose script.
- Preserve backward compatibility where possible (script names, arguments, exit codes) because consumers may call scripts directly from their CI or Makefiles.
- When changing a script, consider how it behaves both in CI and when run locally (WSL, Ubuntu, other Debian-based distros).

## Dev stack

Runtime deps:
- bash
- git
- git-lfs
- GNU coreutils
- dos2unix
- python3 3.11+ and git-cliff (`git-changelog.py`)

Dev deps:
- shellcheck (`make lint`; installed via apt-get on Ubuntu/WSL or dnf on Fedora when missing)
- bats (`make test`, git submodules under `tests/bats`)

## Documentation Discovery

Before making changes, familiarize yourself with the project documentation:

1. First, search the repository root for `README.md` and any other `*.md` files.
2. Then search recursively for project documentation files, including `*.drawio`, `*.md`, `*.pdf`, `*.png`, and `*.txt`.
3. Exclude root-level files already covered by step 1.
4. Skip files whose names indicate that they document an external protocol, framework, library, or third-party solution rather than this repository.
5. Treat docs in the repository root, `./docs`, `./.docs`, and `./man`, `./.man` as whole-repository documentation.
6. Treat docs elsewhere as documentation for the directory where they live and its subdirectories.

## Documentation Maintenance

- Every new or renamed script has to be reflected in the TL;DR table in [README.md](README.md).
- Keep usage details in the script itself (`usage()` printed on `-h` / `--help`), do not duplicate them in README.

## Development Principles

- CHANGELOG.md file maintenance (if such file exists):
  - simple sentences describing the change without complex technical details (exception would be that there is no other better place to put certain info for other dev-team members).
  - increment patch/minor/major according to semver recommendation (except docs modification since it doesnt provide any functional change; same rule applies to any file which doesn't change the behavior of the scripts from the functional perspective).
  - no `[Unreleased]` section, entries always go under the current `version` (under a new heading once `version` is incremented).
- Do not over-complicate the things. Take simplicity as prio and do not produce code which will be not used at all. Less code, less bugs and less to maintain, read and understand (KISS principle).
- Wherever you find similar code please try to re-use if possible, applicable and basically it makes sense in given scenario, instead of duplicating the same/similar functionality over and over (DRY principle).
- Follow DRY, KISS, YAGNI, and SOLID where they apply.
- Use judgment instead of applying those principles mechanically. A small focused solution is sometimes more useful than a new abstraction.
- Prefer existing repository patterns over new abstractions.
- Keep changes focused and avoid unrelated refactors.
- Ensure new JSON, TOML, and YAML properties or array items are added in alphabetical order when the format and local style allow it.
- Once comments have been added or updated (if any), please follow these guidelines:
  - only in critical paths, key files, and important scripts
  - only if absolutely necessary
  - only where another developer could not easily infer the author's intent behind a particular change or feature.

## Shell Guidelines

- Start with `#!/usr/bin/env bash` and `set -euo pipefail`.
- Provide `usage()` and handle `-h` / `--help`.
- Use existing `log()` (`== message` on stdout) and `die()` (`ERROR: message` on stderr, exit 1) helpers convention.
- Quote variables, prefer `[[ ]]` over `[ ]`, use `--` before paths passed to `git`, `rm` etc.
- Do not assume current working directory; resolve repository root via `git rev-parse --show-toplevel` or accept it as an argument.
- Scripts which commit or push have to say so clearly in their `usage()` and fail early on dirty index or detached HEAD.
- LF line endings and executable bit are mandatory (see `.editorconfig`, `.gitattributes` and `scripts/unix/perms.sh`).

## Validation

- Run `make lint test` (shellcheck and bats tests).
- Bats tests live in `tests/<domain>.bats` (one file per `scripts/<domain>` folder); extend them when changing the behavior of a covered script.
- Run the changed script locally against a throwaway repository / folder, especially when it modifies git state.
- Documentation-only changes: review rendered Markdown when practical.
