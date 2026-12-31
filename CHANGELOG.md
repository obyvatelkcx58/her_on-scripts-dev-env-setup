# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.4.2] - 2026-12-31

### Fixed

- `make-help.sh` no longer prints lines one column wider than the terminal, which wrapped a full line a second time, and leaves no blank at the end of a wrapped line. `COLUMNS`, when set, overrides the width of the terminal.
- `make-help.sh` sorts by the target name alone, byte by byte: the order no longer depends on the locale, nor on what follows the name in the makefile (`aaa` now comes before `aaa-b` whatever their prerequisites).

## [1.4.1] - 2026-12-26

### Fixed

- `git-lfs-force-push.sh` no longer stops with "LFS content missing locally" when the pushed history has an empty file (e.g. `.gitkeep`), LFS-tracked or not: git-lfs lists such a file among the objects to push, but never stores or uploads it.

## [1.4.0] - 2026-12-21

### Added

- `git-rename-submodule.sh`: moves a git submodule to another path and renames it to match, as if it had been added there: its folder, its section in `.gitmodules` and `.git/config` and its git directory under `.git/modules`. The folder may be named differently than the repository it holds. Nothing is cloned again; the checked out commit, local changes and nested submodules stay as they are. The rename is staged like `git mv` does, nothing is committed or pushed.

## [1.3.1] - 2026-12-19

### Fixed

- `git-sync-branch.sh` (and so `git-lfs-sync.sh`) no longer touches the work inside submodules: its checkout does not recurse into them even with `submodule.recurse` set, and it stops when a submodule has commits checked out which no branch or tag of it has, instead of leaving them behind.

## [1.3.0] - 2026-12-19

### Added

- `git-sync-branch.sh`: switches to a branch and brings it to its upstream where a plain checkout or pull gets stuck, without losing local work. When the upstream history got rewritten and force-pushed (no commit in common), the branch is kept as `backup/<branch>-<timestamp>` and reset to the upstream, like `git-sync-submodules.sh` does for submodules. It also cleans up after a checkout stopped halfway and checks out the submodules added upstream afterwards.

### Changed

- `git-lfs-sync.sh` is now `git-sync-branch.sh` run without LFS downloads, followed by `git lfs pull`, so it follows rewritten upstreams too and downloads the LFS files of submodules as well.

## [1.2.1] - 2026-12-19

### Added

- `git-lfs-sync.sh`: switches to a branch and fast-forwards it to its upstream without downloading the LFS files of the commits in between, then downloads those of the result only. A commit whose LFS object never reached the server therefore no longer stops the checkout or the pull. It also cleans up after a checkout which such an object stopped halfway, overwriting only files identical to the branch or its upstream, and refuses whenever local work could be lost.

## [1.1.2] - 2026-12-13

### Changed

- `git-sync-submodules.sh`: a branch reset because its upstream history got rewritten is reported as a warning, an Azure Pipelines / GitHub Actions one too, like the fallbacks of `git-init-submodules.sh`.

## [1.1.1] - 2026-12-13

### Fixed

- `git-sync-submodules.sh`: a branch whose upstream history got rewritten is reset without checking out its old history first, so there are no `unable to rmdir` warnings for submodules only the new history has.

## [1.1.0] - 2026-12-13

### Added

- `git-init-submodules.sh`: checks out the submodules, nested ones included, at the commits recorded by their parents, like `git submodule update --init --recursive`. When a recorded commit is gone from its remote (history rewritten and force-pushed), it checks out the `tag` or `branch` tip configured in `.gitmodules` (the remote's default branch when none) with a warning, an Azure Pipelines / GitHub Actions one too, instead of failing. `--depth`, optional submodule paths.

### Changed

- `git-sync-submodules.sh`: a submodule whose history got rewritten and force-pushed no longer stops it. A local branch sharing no commit with the new one is reset to it and kept as `backup/<branch>-<timestamp>`; local changes still stop it. A recorded commit gone from its remote is checked out by `git-init-submodules.sh` instead.

## [1.0.1] - 2026-12-13

### Added

- `git-changelog.py`: generates a changelog with git-cliff, grouped by the version stored in a file (plain `version` file or a TOML key such as `workspace.package.version` in `Cargo.toml`) at each commit instead of tags, so it works with parallel release branches. With `--release-commit` the changes are listed under the version CI released them in. No Unreleased section: hand-written notes are moved below the version that releases them. Default config `scripts/git/cliff.toml` (merged pull requests as entries), a repository's own `cliff.toml` wins.
- `git-dir-identity.sh`: gives every repository under the given folders (recursively) a git identity of its own, e.g. a private GitHub account next to the global company one: name / email, an SSH key used for pull / push and commit signing, HTTPS credentials kept apart from the global ones. Re-runs change only what differs; global settings, other `includeIf` entries and repository settings stay untouched. `--status`, `--check` (SSH login as the right account, email and remote access of each repository), `--remove`, `--dry-run`.
- `git-lfs-split-big.sh`, `git-lfs-force-push.sh`, `git-lfs-join-big.sh`: files bigger than `SPLIT_SIZE` split into LFS-tracked parts, LFS objects pushed first (retried, already uploaded ones skipped) over HTTP/1.1, originals rebuilt and verified against their `.sha256` after checkout.
- `git-remove-submodule.sh`: fully removes a git submodule (deinit, `.gitmodules`, `.git/modules`), commits the removal and pushes with `--force-with-lease`.
- `git-repos-status.sh`: one line per git repository directly under a folder with its branch and what is not committed or pushed yet. `--fetch` fetches them first (in parallel, never prompting for a password), `--dirty-only` leaves out the clean ones.
- `git-sync-submodules.sh`: recursively checks out every submodule on the `branch` configured in `.gitmodules` and pulls it, including nested submodules added on a parent's branch tip; tag-pinned submodules stay untouched. `--no-recursive`.
- `make-help.sh`: prints the Makefile targets documented with a `##` comment, sorted and wrapped to the terminal width.
- `perms.sh`: makes `.sh`, `.ps1`, `.lua`, `.js`, `.ts` and `.py` files executable and converts CRLF to LF, skipping `.git`, build output, submodules and nested repositories.
- `wrap-stderr.sh`: runs a command and, when it fails, prints its last `TAIL_N` stderr lines once again.
- `dev`: bats tests of the scripts (`make test`; bats-core, bats-support and bats-assert as submodules under `tests/bats`), shellcheck (`make lint`), pre-commit hooks (commitizen, gitleaks), `.editorconfig`, `.gitattributes`.
