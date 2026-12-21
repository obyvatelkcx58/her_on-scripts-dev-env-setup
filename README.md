# her_on-scripts-dev-env-setup

Mostly shell, python dev helper scripts to setup dev environment anytime, anywhere. Written with idempotency in mind and mine :) (and who knows maybe other devs/agents) convenience..

## Introduction

This project keeps generic, script or shell helper scripts (git, unix, etc) used across repositories, both by developers on their local machines and by CI build agents.

Unlike [her_on-scripts-dev-rust-env-setup](https://github.com/obyvatelkcx58/her_on-scripts-dev-rust-env-setup), there is nothing Rust specific here. Scripts should work for any repository: Rust, Python, Node, Deno, Lua, Yocto/PetaLinux, docs-only etc.

Not meant to store any CI templates.

> This project is meant to be referenced in other repositories as git submodule or the scripts can be called directly from a local clone.

## Contributing

Contribution rules and project workflow notes live in [CONTRIBUTING.md](CONTRIBUTING.md). AI agents should read [AGENTS.md](AGENTS.md) as well.

## TL;DR

| Script                                | Scope         | Description                                                                                                                                          |
|---------------------------------------|---------------|------------------------------------------------------------------------------------------------------------------------------------------------------|
| `scripts/git/git-changelog.py`        | **DEV**       | Generates a changelog with git-cliff by the version in a file at each commit, not tags. Default config next to it, a repo's own cliff.toml wins.     |
| `scripts/git/git-dir-identity.sh`     | **DEV**       | Gives repositories under given folders (recursively) a git identity of their own: name/email, SSH key, signing. Re-runnable, other config untouched. |
| `scripts/git/git-init-submodules.sh`  | **DEV \| CI** | Like `git submodule update --init --recursive`, but a recorded commit gone from its remote is replaced by the tag/branch tip from `.gitmodules`.     |
| `scripts/git/git-lfs-force-push.sh`   | **DEV**       | Pushes LFS objects first (retried, already uploaded ones are skipped), then the branch, over HTTP/1.1. Refuses LFS objects bigger than `SPLIT_SIZE`. |
| `scripts/git/git-lfs-join-big.sh`     | **DEV \| CI** | Rebuilds files split by `git-lfs-split-big.sh` from `<file>.part-NN` and verifies them against `<file>.sha256`. Meant for post-checkout/merge hooks. |
| `scripts/git/git-lfs-split-big.sh`    | **DEV**       | Splits files bigger than `SPLIT_SIZE` (default 1G) into LFS-tracked `<file>.part-NN` + `<file>.sha256`, ignores the original and stages the result.  |
| `scripts/git/git-lfs-sync.sh`         | **DEV**       | `git-sync-branch.sh` without LFS downloads on the way, then `git lfs pull` (submodules too): an LFS object missing in an older commit can't stop it. |
| `scripts/git/git-remove-submodule.sh` | **DEV**       | Fully removes a git submodule (deinit, `.gitmodules`, `.git/modules`), commits the removal and pushes the current branch with `--force-with-lease`.  |
| `scripts/git/git-rename-submodule.sh` | **DEV**       | Moves a submodule to another path and renames it to match (`.gitmodules`, `.git/config`, `.git/modules`), nested ones kept. Staged, not committed.   |
| `scripts/git/git-repos-status.sh`     | **DEV**       | Prints branch and uncommitted/unpushed changes (files, commits ahead/behind) of each git repo directly under a folder, optionally fetched first.     |
| `scripts/git/git-sync-branch.sh`      | **DEV**       | Brings a branch to its upstream where checkout/pull gets stuck: follows a rewritten history (old kept as backup), cleans up interrupted checkouts.   |
| `scripts/git/git-sync-submodules.sh`  | **DEV \| CI** | Recursively checks out every submodule on the `branch` configured in `.gitmodules` and pulls it. Submodules pinned via `tag` are left untouched.     |
| `scripts/unix/make-help.sh`           | **DEV**       | Prints Makefile targets documented with a `##` comment, sorted and wrapped to the terminal width. Meant to back a `make help` target.                |
| `scripts/unix/perms.sh`               | **DEV \| CI** | Makes `.sh`, `.ps1`, `.lua`, `.js`, `.ts` and `.py` files executable, converts CRLF to LF. Skips `.git`, `build`, `dist`, `target` and submodules.   |
| `scripts/unix/wrap-stderr.sh`         | **CI**        | Runs given command and, when it fails, prints the last `TAIL_N` (default 200) stderr lines once again so the root cause is visible in CI logs.       |

Every script prints its usage with `-h` / `--help` (except `wrap-stderr.sh` which passes all arguments to the wrapped command and `git-lfs-*.sh` which describe their usage in the header comment).

## Getting Started

Runtime deps:
- bash
- git
- git-lfs (`git-lfs-*.sh` only)
- openssh-client (`git-dir-identity.sh` only)
- GNU coreutils (`git-lfs-*.sh` rely on `numfmt`, `split`, `sha256sum` and `stat -c`, `git-rename-submodule.sh` on `realpath --relative-to`)
- dos2unix (`perms.sh` only)
- python3 3.11+ and git-cliff (`git-changelog.py` only)
- optional: shellcheck

Examples:

```bash
# sync all submodules of the current repo to their configured branches
./scripts/git/git-sync-submodules.sh

# fetch every repository in ~/Projects, then print branch and uncommitted/unpushed changes of the dirty ones
./scripts/git/git-repos-status.sh --fetch --dirty-only ~/Projects

# commit / push as a private GitHub account in ~/src/private and ~/src/oss (recursively),
# the global (company) identity everywhere else; re-run with other folders to change the list
./scripts/git/git-dir-identity.sh --name jdoe --email 12345678+jdoe@users.noreply.github.com \
    --ssh-key ~/.ssh/id_ed25519_jdoe ~/src/private ~/src/oss
# does it work: SSH login as jdoe, email and remote access of each repository there
./scripts/git/git-dir-identity.sh --check

# check out the submodules (recursively) at the recorded commits; one gone from its remote
# (history rewritten) is replaced by its branch tip with a warning instead of failing
./scripts/git/git-init-submodules.sh --depth 1 -- third_party/foo

# move a submodule to another folder, under another name if wanted; staged like git mv does,
# nothing is committed or pushed
./scripts/git/git-rename-submodule.sh . third_party/foo deps/bar

# remove submodule and push the change (be aware it pushes!)
./scripts/git/git-remove-submodule.sh . third_party/foo

# split files bigger than 500M into LFS parts, push them, rebuild originals after clone
SPLIT_SIZE=500M ./scripts/git/git-lfs-split-big.sh
./scripts/git/git-lfs-force-push.sh origin HEAD:feature/foo
./scripts/git/git-lfs-join-big.sh

# print version of this repository used as submodule
cat ./version

# fix permissions and line endings, skip given folder
./scripts/unix/perms.sh --use-cwd --skip third_party

# re-print last 50 stderr lines once the command fails
TAIL_N=50 ./scripts/unix/wrap-stderr.sh make ci
```

### New machine: private GitHub account from scratch

Full flow for a fresh machine (laptop, Raspberry Pi 5, WSL etc.), next to a main account or on its own. Each machine gets an SSH key of its own, so a lost one is revoked on GitHub without touching the others.

```bash
GH_USER=jdoe
KEY=~/.ssh/id_ed25519_$GH_USER

# 1. deps: Debian / Ubuntu / Raspberry Pi OS (Fedora: sudo dnf install -y git openssh-clients curl)
sudo apt-get update && sudo apt-get install -y git openssh-client curl

# 2. public repository, so cloning over HTTPS needs no key yet
mkdir -p ~/Projects/github
git clone https://github.com/obyvatelkcx58/her_on-scripts-dev-env-setup.git ~/Projects/github/her_on-scripts-dev-env-setup
cd ~/Projects/github/her_on-scripts-dev-env-setup

# 3. new key of this machine; with a passphrase run `ssh-add "$KEY"` before step 6, --check never prompts
mkdir -p -m 700 ~/.ssh
ssh-keygen -t ed25519 -C "$GH_USER@$(hostname)" -f "$KEY"

# 4. the account in ~/Projects/github only (recursively); add --dry-run to preview
GH_ID=$(curl -fsSL "https://api.github.com/users/$GH_USER" | sed -n 's/^ *"id": *\([0-9]*\).*/\1/p')
./scripts/git/git-dir-identity.sh --name "$GH_USER" --email "$GH_ID+$GH_USER@users.noreply.github.com" \
    --ssh-key "$KEY" ~/Projects/github
# sign the commits made there, optional
git config -f ~/.config/git/identities/private.gitconfig commit.gpgsign true

# 5. add the public key at https://github.com/settings/ssh/new, logged in as that account:
#    once as Authentication Key, once more as Signing Key (signed commits show as unverified without it)
cat "$KEY.pub"

# 6. does it work: SSH login, email and remote access of each repository
./scripts/git/git-dir-identity.sh --check
```

Remotes stay as they are (`https://github.com/...`), git rewrites them to SSH in the given folders only. `git-dir-identity.sh --remove` undoes it.

## Tests

`make lint` runs shellcheck on `scripts/*/*.sh` and `tests/*.bats`, `make test` runs the bats tests in `tests/*.bats` (scripts run against throwaway git repositories).

bats-core, bats-support and bats-assert are git submodules under `tests/bats`, pinned to tags. They are marked `update = none` in `.gitmodules`, so recursive submodule updates in repositories using this one as a submodule skip them; `make test` checks them out via `make bats-init`.

## License

[Apache License 2.0](LICENSE)
