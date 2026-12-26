#!/usr/bin/env bats

setup() {
    load bats/bats-support/load
    load bats/bats-assert/load

    # Tests neither read nor modify the developer's git config. Submodules are cloned from
    # local paths, which git refuses by default.
    export GIT_CONFIG_GLOBAL="$BATS_TEST_TMPDIR/gitconfig" GIT_CONFIG_NOSYSTEM=1
    git config --global user.name bats
    git config --global user.email bats@localhost
    git config --global init.defaultBranch master
    git config --global protocol.file.allow always

    SCRIPTS="$BATS_TEST_DIRNAME/../scripts/git"
    cd "$BATS_TEST_TMPDIR" || return
}

commit() {
    echo "$2" > "$1/file"
    git -C "$1" add file
    git -C "$1" commit -q -m "$2"
}

repo() {
    git init -q "$1"
    commit "$1" init
}

lfs_repo() {
    git init -q repo
    echo '*.part-[0-9][0-9] filter=lfs diff=lfs merge=lfs -text' > repo/.gitattributes
    git -C repo add .gitattributes
    git -C repo commit -q -m init
    seq 1000 > repo/big.txt
}

# Rewrites the history of $1 so that the commits recorded before are gone from it.
rewrite() {
    git -C "$1" commit -q --amend -m rewritten
    git -C "$1" reflog expire --expire=now --all
    git -C "$1" gc -q --prune=now
}

@test "git-sync-submodules.sh: checks out the configured branch and pulls it" {
    repo child
    repo super
    git -C super submodule add -q -b master "$PWD/child" child
    git -C super commit -q -m "add child"
    git clone -q super work
    "$SCRIPTS/git-sync-submodules.sh" work > /dev/null
    commit child v2

    run "$SCRIPTS/git-sync-submodules.sh" work
    assert_success
    assert_equal "$(git -C work/child rev-parse --abbrev-ref HEAD)" master
    assert_equal "$(git -C work/child rev-parse HEAD)" "$(git -C child rev-parse HEAD)"
}

@test "git-sync-submodules.sh: initializes nested submodules added on the parent's branch tip" {
    repo leaf
    repo child
    repo super
    git -C super submodule add -q -b master "$PWD/child" child
    git -C super commit -q -m "add child"
    # super keeps recording the child commit from before leaf was added.
    git -C child submodule add -q -b master "$PWD/leaf" leaf
    git -C child commit -q -m "add leaf"
    git clone -q super work

    run "$SCRIPTS/git-sync-submodules.sh" work
    assert_success
    assert [ -f work/child/leaf/file ]
    assert_equal "$(git -C work/child/leaf rev-parse --abbrev-ref HEAD)" master
}

@test "git-sync-submodules.sh: leaves tag-pinned and unconfigured submodules as recorded" {
    repo pinned
    git -C pinned tag v1
    repo plain
    repo super
    git -C super submodule add -q "$PWD/pinned" pinned
    git -C super submodule add -q "$PWD/plain" plain
    git -C super config -f .gitmodules submodule.pinned.tag v1
    git -C super commit -q -am "add submodules"
    commit pinned v2
    commit plain v2
    git clone -q super work

    run "$SCRIPTS/git-sync-submodules.sh" work
    assert_success
    assert_line --partial "pinned: pinned @ v1"
    assert_line --partial "plain: SKIP"
    assert_equal "$(git -C work/pinned rev-parse HEAD)" "$(git -C pinned rev-parse v1)"
    assert_equal "$(git -C work/plain rev-parse HEAD)" "$(git -C plain rev-parse HEAD~)"
}

@test "git-sync-submodules.sh: --no-recursive keeps nested submodules on the commits recorded by their parent" {
    repo leaf
    repo child
    repo super
    git -C child submodule add -q -b master "$PWD/leaf" leaf
    git -C child commit -q -m "add leaf"
    git -C super submodule add -q -b master "$PWD/child" child
    git -C super commit -q -m "add child"
    git clone -q super work
    commit leaf v2
    commit child v2

    run "$SCRIPTS/git-sync-submodules.sh" --no-recursive work
    assert_success
    assert_equal "$(git -C work/child rev-parse HEAD)" "$(git -C child rev-parse HEAD)"
    assert_equal "$(git -C work/child/leaf rev-parse HEAD)" "$(git -C leaf rev-parse HEAD~)"
    assert_equal "$(git -C work/child status --porcelain)" ""
}

@test "git-sync-submodules.sh: --no-recursive moves checked out 'update = none' submodules, skips the others" {
    repo leaf
    repo tool
    repo child
    repo super
    git -C child submodule add -q -b master "$PWD/leaf" leaf
    git -C child submodule add -q -b master "$PWD/tool" tool
    git -C child config -f .gitmodules submodule.leaf.update none
    git -C child config -f .gitmodules submodule.tool.update none
    git -C child commit -q -am "add leaf and tool"
    git -C super submodule add -q -b master "$PWD/child" child
    git -C super commit -q -m "add child"
    git clone -q super work
    "$SCRIPTS/git-sync-submodules.sh" --no-recursive work > /dev/null
    git -C work/child submodule update --checkout --quiet -- leaf
    # child moves its leaf pointer forward on its branch tip.
    commit leaf v2
    git -C child/leaf pull -q --ff-only origin master
    git -C child commit -q -am "bump leaf"

    run "$SCRIPTS/git-sync-submodules.sh" --no-recursive work
    assert_success
    assert_equal "$(git -C work/child/leaf rev-parse HEAD)" "$(git -C leaf rev-parse HEAD)"
    assert [ ! -f work/child/tool/file ]
    assert_equal "$(git -C work/child status --porcelain)" ""
}

@test "git-sync-submodules.sh: resets a branch whose upstream history got rewritten, keeps the old one as backup" {
    repo child
    repo super
    git -C super submodule add -q -b master "$PWD/child" child
    git -C super commit -q -m "add child"
    git clone -q super work
    "$SCRIPTS/git-sync-submodules.sh" work > /dev/null
    old=$(git -C work/child rev-parse HEAD)
    rewrite child
    echo local > work/child/file

    run "$SCRIPTS/git-sync-submodules.sh" work
    assert_failure
    assert_line --partial "has local changes"
    assert_equal "$(git -C work/child rev-parse master)" "$old"

    git -C work/child checkout -q -- file
    run "$SCRIPTS/git-sync-submodules.sh" work
    assert_success
    assert_line --partial "WARNING: child: origin/master got rewritten, master reset to it, the old one kept as backup/master-"
    assert_equal "$(git -C work/child rev-parse --abbrev-ref HEAD)" master
    assert_equal "$(git -C work/child rev-parse HEAD)" "$(git -C child rev-parse HEAD)"
    assert_equal "$(git -C work/child for-each-ref --format='%(objectname)' refs/heads/backup/)" "$old"
}

@test "git-sync-submodules.sh: resets a rewritten branch without checking out its old history first" {
    repo leaf
    repo child
    repo super
    git -C super submodule add -q -b master "$PWD/child" child
    git -C super commit -q -m "add child"
    git clone -q super work
    "$SCRIPTS/git-sync-submodules.sh" work > /dev/null
    # child's new history brings a submodule its old one doesn't have, super records it.
    rewrite child
    git -C child submodule add -q -b master "$PWD/leaf" leaf
    git -C child commit -q -m "add leaf"
    git -C super/child fetch -q origin
    git -C super/child checkout -q --detach origin/master
    git -C super commit -q -am "bump child"
    git -C work pull -q
    git -C work submodule update -q --init --recursive --checkout child

    run "$SCRIPTS/git-sync-submodules.sh" work
    assert_success
    refute_output --partial "unable to rmdir"
    assert_line --partial "the old one kept as backup/master-"
    assert_equal "$(git -C work/child rev-parse HEAD)" "$(git -C child rev-parse HEAD)"
    assert [ -f work/child/leaf/file ]
}

@test "git-sync-submodules.sh: checks out the branch tip when the recorded commit is gone" {
    repo child
    repo super
    git -C super submodule add -q -b master "$PWD/child" child
    git -C super commit -q -m "add child"
    git clone -q super work
    rewrite child
    commit child v2

    run "$SCRIPTS/git-sync-submodules.sh" work
    assert_success
    assert_line --partial "WARNING: child: recorded commit"
    assert_equal "$(git -C work/child rev-parse --abbrev-ref HEAD)" master
    assert_equal "$(git -C work/child rev-parse HEAD)" "$(git -C child rev-parse HEAD)"
}

@test "git-sync-submodules.sh: rejects unknown options" {
    run "$SCRIPTS/git-sync-submodules.sh" --bogus
    assert_failure
    assert_line --partial "Unknown option: --bogus"
}

@test "git-init-submodules.sh: checks out the commits recorded by the parents, nested submodules included" {
    repo leaf
    repo child
    repo super
    git -C child submodule add -q -b master "$PWD/leaf" leaf
    git -C child commit -q -m "add leaf"
    git -C super submodule add -q -b master "$PWD/child" child
    git -C super commit -q -m "add child"
    git clone -q super work
    commit leaf v2
    commit child v2

    run "$SCRIPTS/git-init-submodules.sh" work
    assert_success
    assert_equal "$(git -C work/child rev-parse HEAD)" "$(git -C child rev-parse HEAD~)"
    assert_equal "$(git -C work/child/leaf rev-parse HEAD)" "$(git -C leaf rev-parse HEAD~)"
    assert_equal "$(git -C work status --porcelain)" ""
}

@test "git-init-submodules.sh: checks out the branch tip when a nested recorded commit is gone" {
    repo leaf
    repo child
    repo mid
    repo super
    git -C mid submodule add -q -b master "$PWD/child" child
    git -C mid commit -q -m "add child"
    git -C super submodule add -q -b master "$PWD/mid" mid
    git -C super commit -q -m "add mid"
    git clone -q super work
    # child's history gets rewritten, its new tip brings a submodule of its own.
    rewrite child
    git -C child submodule add -q -b master "$PWD/leaf" leaf
    git -C child commit -q -m "add leaf"

    run "$SCRIPTS/git-init-submodules.sh" --depth 1 work
    assert_success
    assert_line --partial "WARNING: child: recorded commit"
    assert_equal "$(git -C work/mid rev-parse HEAD)" "$(git -C mid rev-parse HEAD)"
    assert_equal "$(git -C work/mid/child rev-parse HEAD)" "$(git -C child rev-parse HEAD)"
    assert [ -f work/mid/child/file ]
    assert [ -f work/mid/child/leaf/file ]
    assert_equal "$(git -C work/mid status --porcelain)" " M child"
}

@test "git-init-submodules.sh: checks out the configured tag when the recorded commit is gone" {
    repo child
    git -C child tag v1
    repo super
    git -C super submodule add -q "$PWD/child" child
    git -C super config -f .gitmodules submodule.child.tag v1
    git -C super commit -q -am "add child"
    git clone -q super work
    git -C child tag -d v1 > /dev/null
    rewrite child
    git -C child tag v1
    commit child v2

    run "$SCRIPTS/git-init-submodules.sh" work
    assert_success
    assert_line --partial "checked out tag v1"
    assert_equal "$(git -C work/child rev-parse HEAD)" "$(git -C child rev-parse v1)"
    assert_equal "$(cat work/child/file)" init
}

@test "git-init-submodules.sh: fails without a fallback when the submodule cannot be cloned" {
    repo child
    repo super
    git -C super submodule add -q "$PWD/child" child
    git -C super commit -q -m "add child"
    git clone -q super work
    rm -rf child

    run "$SCRIPTS/git-init-submodules.sh" work
    assert_failure
    assert_line --partial "ERROR: child: git submodule update failed"
}

@test "git-init-submodules.sh: skips 'update = none' submodules unless given as paths" {
    repo tool
    repo plain
    repo super
    git -C super submodule add -q "$PWD/tool" tool
    git -C super submodule add -q "$PWD/plain" plain
    git -C super config -f .gitmodules submodule.tool.update none
    git -C super commit -q -am "add submodules"
    git clone -q super work

    run "$SCRIPTS/git-init-submodules.sh" work
    assert_success
    assert_line --partial "tool: SKIP, update = none"
    assert [ -f work/plain/file ]

    run "$SCRIPTS/git-init-submodules.sh" work -- tool/
    assert_success
    assert [ -f work/tool/file ]
}

@test "git-init-submodules.sh: rejects unknown options and paths which are not submodules" {
    run "$SCRIPTS/git-init-submodules.sh" --bogus
    assert_failure
    assert_line --partial "Unknown option: --bogus"

    repo super
    run "$SCRIPTS/git-init-submodules.sh" super -- file
    assert_failure
    assert_line --partial "Not a submodule"
}

@test "git-rename-submodule.sh: moves a submodule under another name, keeps nested submodules and local work" {
    repo leaf
    repo child
    repo super
    git -C child submodule add -q -b master "$PWD/leaf" leaf
    git -C child commit -q -m "add leaf"
    git -C super submodule add -q -b master "$PWD/child" third_party/child
    git -C super commit -q -m "add child"
    git clone -q --recurse-submodules super work
    echo mine >> work/third_party/child/leaf/file

    run "$SCRIPTS/git-rename-submodule.sh" work third_party/child deps/tools/kid
    assert_success
    assert [ ! -e work/third_party ]
    assert [ ! -e work/.git/modules/third_party ]
    assert_equal "$(git -C work config -f .gitmodules --get-regexp '^submodule\.')" \
        "$(printf 'submodule.deps/tools/kid.%s\n' 'path deps/tools/kid' "url $PWD/child" \
            'branch master')"
    assert_equal "$(git -C work config --get submodule.deps/tools/kid.url)" "$PWD/child"
    assert_equal "$(git -C work diff --cached --name-status)" \
        "$(printf '%s\t%s\n' M .gitmodules R100 $'third_party/child\tdeps/tools/kid')"
    assert_equal "$(git -C work rev-parse HEAD)" "$(git -C super rev-parse HEAD)"
    assert_equal "$(git -C work/deps/tools/kid rev-parse --show-toplevel)" \
        "$(realpath work/deps/tools/kid)"
    assert_equal "$(git -C work/deps/tools/kid/leaf rev-parse --show-toplevel)" \
        "$(realpath work/deps/tools/kid/leaf)"
    assert_equal "$(git -C work/deps/tools/kid/leaf rev-parse HEAD)" "$(git -C leaf rev-parse HEAD)"
    assert_equal "$(tail -n 1 work/deps/tools/kid/leaf/file)" mine

    # Once committed, git has nothing to clone or check out again and the submodule still syncs.
    git -C work/deps/tools/kid/leaf checkout -q -- file
    git -C work commit -q -m "rename child"
    run git -C work submodule update --init --recursive
    assert_success
    assert_output ""
    commit child v2
    run "$SCRIPTS/git-sync-submodules.sh" work
    assert_success
    assert_equal "$(git -C work/deps/tools/kid rev-parse HEAD)" "$(git -C child rev-parse HEAD)"

    run "$SCRIPTS/git-rename-submodule.sh" work deps/tools/kid deps/tools/kid
    assert_success
    assert_line --partial "Nothing to do"
}

@test "git-rename-submodule.sh: takes a name or a path, also of a submodule which is not checked out" {
    repo child
    repo super
    git -C super submodule add -q --name lib "$PWD/child" third_party/child
    git -C super commit -q -m "add child"
    git clone -q super work

    run "$SCRIPTS/git-rename-submodule.sh" work lib vendor/child
    assert_success
    assert_equal "$(git -C work config -f .gitmodules --get-regexp '^submodule\..*\.path$')" \
        "submodule.vendor/child.path vendor/child"
    git -C work submodule update -q --init
    assert [ -f work/vendor/child/file ]
    assert [ -d work/.git/modules/vendor/child ]

    run "$SCRIPTS/git-rename-submodule.sh" work ./vendor/child/ libs/kid
    assert_success
    assert [ ! -e work/vendor ]
    assert [ -d work/.git/modules/libs/kid ]
    assert_equal "$(git -C work/libs/kid rev-parse --show-toplevel)" "$(realpath work/libs/kid)"
    assert_equal "$(git -C work submodule status)" \
        " $(git -C child rev-parse HEAD) libs/kid (heads/master)"
}

@test "git-rename-submodule.sh: renames the submodule it is run from" {
    repo child
    repo super
    git -C super submodule add -q "$PWD/child" child
    git -C super commit -q -m "add child"
    git clone -q --recurse-submodules super work
    cp "$SCRIPTS/git-rename-submodule.sh" work/child/rename.sh

    run work/child/rename.sh work child deps/kid
    assert_success
    assert_line "== DONE"
    assert [ -x work/deps/kid/rename.sh ]
    assert_equal "$(git -C work/deps/kid status --porcelain)" "?? rename.sh"
}

@test "git-rename-submodule.sh: rejects unknown options and what cannot be renamed, changing nothing" {
    run "$SCRIPTS/git-rename-submodule.sh" --bogus
    assert_failure
    assert_line --partial "Unknown option: --bogus"

    repo child
    repo other
    repo super
    git -C super submodule add -q "$PWD/child" child
    git -C super submodule add -q "$PWD/other" other
    git -C super commit -q -m "add submodules"
    git clone -q --recurse-submodules super work
    echo taken > work/taken
    mkdir -p work/.git/modules/left/behind

    run "$SCRIPTS/git-rename-submodule.sh" work child
    assert_failure
    assert_line --partial "Expected <repo-root> <submodule> <new-path>"

    run "$SCRIPTS/git-rename-submodule.sh" work missing deps/kid
    assert_failure
    assert_line --partial "Not a submodule"

    run "$SCRIPTS/git-rename-submodule.sh" work child deps/../kid
    assert_failure
    assert_line --partial "relative to the repository root"

    run "$SCRIPTS/git-rename-submodule.sh" work child taken
    assert_failure
    assert_line --partial "Already exists: taken"

    run "$SCRIPTS/git-rename-submodule.sh" work child other/kid
    assert_failure
    assert_line --partial "other/kid collides with the submodule other"

    run "$SCRIPTS/git-rename-submodule.sh" work child child/kid
    assert_failure
    assert_line --partial "are inside one another"

    run "$SCRIPTS/git-rename-submodule.sh" work child left/behind
    assert_failure
    assert_line --partial "knows a submodule named left/behind already"

    echo "# note" >> work/.gitmodules
    run "$SCRIPTS/git-rename-submodule.sh" work child deps/kid
    assert_failure
    assert_line --partial ".gitmodules has unstaged changes"
    git -C work checkout -q -- .gitmodules

    assert_equal "$(git -C work status --porcelain)" "?? taken"
    assert [ ! -e work/deps ]
    assert_equal "$(git -C work submodule status)" \
        "$(printf ' %s %s (heads/master)\n' "$(git -C child rev-parse HEAD)" child \
            "$(git -C other rev-parse HEAD)" other)"
}

@test "git-lfs-*-big.sh: split stages LFS parts that join rebuilds the original from" {
    lfs_repo
    cd repo || return
    cp big.txt ../original

    SPLIT_SIZE=1K run "$SCRIPTS/git-lfs-split-big.sh"
    assert_success
    run git status --porcelain
    assert_output "$(printf 'A  %s\n' .gitignore big.txt.part-0{0..3} big.txt.sha256)"

    git commit -q -m split
    rm big.txt
    run "$SCRIPTS/git-lfs-join-big.sh"
    assert_success
    assert_output "joining: big.txt (4 parts)"
    cmp big.txt ../original
}

@test "git-lfs-join-big.sh: refuses parts that do not match the checksum" {
    lfs_repo
    cd repo || return
    SPLIT_SIZE=1K "$SCRIPTS/git-lfs-split-big.sh" > /dev/null
    git commit -q -m split
    rm big.txt
    echo corrupt >> big.txt.part-01

    run "$SCRIPTS/git-lfs-join-big.sh"
    assert_failure 1
    assert_output --partial "error: big.txt checksum mismatch"
    assert [ ! -e big.txt ]
    assert [ ! -e big.txt.joining ]
}

@test "git-lfs-split-big.sh: refuses to split when the parts would not be LFS-tracked" {
    git init -q repo
    cd repo || return
    seq 1000 > big.txt

    SPLIT_SIZE=1K run "$SCRIPTS/git-lfs-split-big.sh"
    assert_failure 1
    assert_output --partial "big.txt.part-NN is not LFS-tracked"
    assert [ ! -e big.txt.part-00 ]
}

@test "git-lfs-force-push.sh: an empty file in the pushed history is not a missing LFS object" {
    git init -q --bare origin.git
    git init -q repo
    cd repo || return
    git lfs install --local > /dev/null
    git lfs track '*.bin' > /dev/null
    git remote add origin "$BATS_TEST_TMPDIR/origin.git"
    echo v1 > big.bin
    touch .gitkeep
    git add -A
    git commit -q -m init

    run "$SCRIPTS/git-lfs-force-push.sh"
    assert_success
    assert_line --partial "LFS: 1 file(s)"
    assert_equal "$(git -C ../origin.git rev-parse master)" "$(git rev-parse HEAD)"
}

@test "git-changelog.py: lists changes under the release containing them, notes under the next one" {
    command -v git-cliff > /dev/null || skip "git-cliff is not installed"
    git init -q repo
    cd repo || return
    printf '%s\n' '[changelog]' 'header = "# Changelog"' '[git]' 'conventional_commits = true' \
        'commit_parsers = [{ message = "^feat", group = "Added" }, { message = ".*", skip = true }]' \
        > cliff.toml
    echo 1.0.0 > version
    git add .
    git commit -q -m "chore: init"
    commit . "feat: first"
    echo 1.0.1 > version
    git commit -q -am "chore(release): bump"
    printf '%s\n' '## [Unreleased]' '' '### Breaking changes' '' '- Committed note' > CHANGELOG.md
    git add CHANGELOG.md
    commit . "feat: second"
    echo "- Uncommitted note" >> CHANGELOG.md

    run "$SCRIPTS/git-changelog.py" --release-commit '^chore\(release\): bump' --output CHANGELOG.md
    assert_success
    run sed -E 's/ - [0-9]{4}-[0-9]{2}-[0-9]{2}$//' CHANGELOG.md
    assert_output "$(printf '%s\n' '# Changelog' '' '## [1.0.2]' '' \
        '- **Breaking:** Committed note' '- **Breaking:** Uncommitted note' '' '### Added' '' \
        '- Second' '' \
        '## [1.0.1]' '' '### Added' '' '- First' '' \
        '<!-- generated by git-changelog.py and git-cliff -->')"
}

@test "git-changelog.py: lists merged pull requests with its default config when the repository has none" {
    command -v git-cliff > /dev/null || skip "git-cliff is not installed"
    git init -q repo
    cd repo || return
    echo 1.0.0 > version
    git add version
    git commit -q -m "chore: init"
    commit . "feat: branch commit"
    commit . "Merged PR 1: feat(core): add thing"

    run "$SCRIPTS/git-changelog.py"
    assert_success
    assert_line --index 0 "# Changelog"
    assert_line "- **core:** Add thing"
    refute_output --partial "Branch commit"
}

@test "git-repos-status.sh: summarizes branches and changes of the repositories directly under a folder" {
    repo origin
    git clone -q origin work/clean
    git clone -q origin work/dirty
    commit work/dirty v2
    echo v3 > work/dirty/file
    echo new > work/dirty/staged
    git -C work/dirty add staged
    echo new > work/dirty/untracked
    git init -q work/local
    repo work/plain/nested

    run "$SCRIPTS/git-repos-status.sh" work
    assert_success
    assert_output "$(printf '%s\n' 'clean  master  clean' \
        'dirty  master  1 staged, 1 modified, 1 untracked, ahead 1' \
        'local  master  no upstream')"

    run "$SCRIPTS/git-repos-status.sh" --dirty-only work
    assert_success
    assert_output "$(printf '%s\n' 'dirty  master  1 staged, 1 modified, 1 untracked, ahead 1' \
        'local  master  no upstream')"
}

@test "git-repos-status.sh: --fetch updates the upstreams first, reports failed fetches" {
    repo origin
    git clone -q origin work/behind
    git clone -q origin work/broken
    git -C work/broken remote set-url origin "$PWD/missing"
    commit origin v2

    run "$SCRIPTS/git-repos-status.sh" --fetch work
    assert_success
    assert_line --index 0 "== Fetching 2 repositories..."
    assert_line --index 1 "behind  master  behind 1"
    assert_line --index 2 --partial "broken  master  fetch failed: fatal: '$PWD/missing'"
}

# git-dir-identity.sh writes its profile and SSH config under the home folder of the test.
identity() {
    HOME="$BATS_TEST_TMPDIR/home" XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/home/.config" \
        "$SCRIPTS/git-dir-identity.sh" "$@"
}

@test "git-dir-identity.sh: applies the profile to the repositories under the directories only, a re-run changes nothing" {
    git init -q priv/a
    git init -q priv/x/b
    git init -q other

    run identity --name me --email me@priv priv
    assert_success
    assert_equal "$(git -C priv/a config user.email)" me@priv
    assert_equal "$(git -C priv/x/b config user.email)" me@priv
    assert_equal "$(git -C other config user.email)" bats@localhost
    cp "$GIT_CONFIG_GLOBAL" gitconfig.before
    cp home/.config/git/identities/private.gitconfig profile.before

    run identity
    assert_success
    assert_output --partial "in place already"
    cmp gitconfig.before "$GIT_CONFIG_GLOBAL"
    cmp profile.before home/.config/git/identities/private.gitconfig

    run identity --status
    assert_success
    assert_output --partial "x/b  me <me@priv>"
}

@test "git-dir-identity.sh: replaces the directories of the profile, leaves other includeIf entries and settings alone" {
    git init -q a
    git init -q b
    git init -q c
    printf '[user]\n\temail = other@c\n' > other.gitconfig
    git config --global "includeIf.gitdir:$(realpath c)/.path" "$PWD/other.gitconfig"
    identity --name me --email me@priv a b > /dev/null

    GIT_DIR_IDENTITY_DIRS=b run identity
    assert_success
    assert_equal "$(git -C a config user.email)" bats@localhost
    assert_equal "$(git -C b config user.email)" me@priv
    assert_equal "$(git -C c config user.email)" other@c

    run identity --remove
    assert_success
    assert_equal "$(git -C b config user.email)" bats@localhost
    assert_equal "$(git -C c config user.email)" other@c
    assert_equal "$(git config --global user.name)" bats
    run grep -c includeIf "$GIT_CONFIG_GLOBAL"
    assert_output 1
}

@test "git-dir-identity.sh: rewrites the host's remotes to an SSH host offering the key, defined once" {
    mkdir -p home/.ssh
    touch home/.ssh/key home/.ssh/key.pub
    git init -q priv/r
    git init -q other
    identity --name me --email me@priv --host example.com \
        --ssh-key home/.ssh/key priv > /dev/null

    run identity
    assert_success
    run grep -c '^Host example-private$' home/.ssh/config
    assert_output 1
    assert_equal "$(git -C priv/r ls-remote --get-url https://example.com/o/r.git)" \
        git@example-private:o/r.git
    assert_equal "$(git -C other ls-remote --get-url https://example.com/o/r.git)" \
        https://example.com/o/r.git
    assert_equal "$(git -C priv/r config user.signingkey)" "$(realpath home/.ssh/key.pub)"
}

@test "git-dir-identity.sh: --check passes a repository reading its remote, fails a mismatched or unreadable one" {
    repo upstream
    git clone -q upstream priv/good
    git clone -q upstream priv/bad
    identity --name me --email me@priv priv > /dev/null

    run identity --check
    assert_success
    assert_output --partial "ok: origin $PWD/upstream"

    git -C priv/bad config user.email other@x
    git -C priv/bad remote set-url origin "$PWD/missing"
    run identity --check
    assert_failure
    assert_output --partial "own user.email in git config --local wins"
    assert_output --partial "FAIL: origin $PWD/missing"
    assert_output --partial "2 problem(s) found"
}

@test "git-dir-identity.sh: rejects a new profile without name and email" {
    run identity priv
    assert_failure
    assert_output --partial "give --name and --email"
}

# origin.git: master = base, then 'missing' whose LFS object never reached it (pushed with
# --no-verify), then 'fixed'. clone: master still at 'missing', HEAD on branch fix = origin/master.
lfs_sync_repos() {
    git init -q --bare origin.git
    git init -q author
    git -C author lfs install --local > /dev/null
    git -C author lfs track '*.bin' > /dev/null
    git -C author remote add origin "$PWD/origin.git"
    echo a1 > author/a.txt
    echo v1 > author/big.bin
    git -C author add -A
    git -C author commit -q -m base
    git -C author push -q origin master 2> /dev/null
    echo a2 > author/a.txt
    echo v2 > author/big.bin
    git -C author commit -q -am missing
    git -C author push -q --no-verify origin master 2> /dev/null
    GIT_LFS_SKIP_SMUDGE=1 git clone -q origin.git clone
    git -C clone lfs install --local > /dev/null
    git -C clone checkout -q -b fix
    echo a3 > clone/a.txt
    echo v3 > clone/big.bin
    git -C clone commit -q -am fixed
    git -C clone push -q origin fix:master 2> /dev/null
    git -C clone fetch -q origin
}

@test "git-lfs-sync.sh: gets out of a checkout that a missing LFS object stopped halfway" {
    lfs_sync_repos
    cd clone || return
    run git checkout master
    assert_failure
    assert_output --partial "smudge filter lfs failed"

    run "$SCRIPTS/git-lfs-sync.sh" master
    assert_success
    assert_equal "$(git symbolic-ref --short HEAD)" master
    assert_equal "$(git rev-parse HEAD)" "$(git rev-parse origin/master)"
    assert_equal "$(cat big.bin)" v3
    assert_equal "$(git status --porcelain)" ""
}

@test "git-sync-branch.sh: refuses a local edit, also when run from a subdirectory, and changes nothing" {
    lfs_sync_repos
    mkdir clone/docs
    cd clone/docs || return
    echo mine >> ../a.txt

    run "$SCRIPTS/git-sync-branch.sh" master
    assert_failure 1
    assert_output --partial "Local change in a.txt"
    assert_equal "$(git symbolic-ref --short HEAD)" fix
    assert_equal "$(tail -n 1 ../a.txt)" mine
}

@test "git-sync-branch.sh: refuses commits the upstream lacks, even behind a tag of the same name" {
    lfs_sync_repos
    cd clone || return
    GIT_LFS_SKIP_SMUDGE=1 git checkout -q master
    commit . local
    git tag master origin/master
    GIT_LFS_SKIP_SMUDGE=1 git checkout -q fix

    run "$SCRIPTS/git-sync-branch.sh" master
    assert_failure 1
    assert_output --partial "master has commits that"
    assert_equal "$(git log -1 --format=%s refs/heads/master)" local
}

@test "git-sync-branch.sh: refuses to leave commits of a detached HEAD behind" {
    lfs_sync_repos
    cd clone || return
    git checkout -q --detach
    commit . detached

    run "$SCRIPTS/git-sync-branch.sh" master
    assert_failure 1
    assert_output --partial "detached HEAD has commits"
    assert_equal "$(git log -1 --format=%s HEAD)" detached
}

@test "git-sync-branch.sh: keeps unreadable untracked files and dangling symlinks" {
    lfs_sync_repos
    cd clone || return
    echo secret > unreadable
    chmod 000 unreadable
    ln -s nowhere dangling

    run "$SCRIPTS/git-sync-branch.sh" master
    assert_success
    assert [ -e unreadable ]
    assert [ -L dangling ]
}

@test "git-sync-branch.sh: refuses an untracked directory where the upstream has a file" {
    lfs_sync_repos
    cd clone || return
    commit . upstream-only
    git push -q origin fix:master 2> /dev/null
    git reset -q --hard HEAD~1
    mkdir file
    echo mine > file/keep

    run "$SCRIPTS/git-sync-branch.sh" master
    assert_failure 1
    assert_output --partial "Untracked file/keep is in the way"
    assert_equal "$(cat file/keep)" mine
}

@test "git-sync-branch.sh: follows an upstream whose history got rewritten, keeping the old branch as backup" {
    git init -q --bare origin.git
    git clone -q origin.git author 2> /dev/null
    commit author old
    git -C author push -q origin master
    git clone -q origin.git clone
    git -C author checkout -q --orphan rewritten
    commit author new
    git -C author push -q --force origin rewritten:master
    cd clone || return

    run "$SCRIPTS/git-sync-branch.sh"
    assert_success
    assert_output --partial "the old one kept as backup/master-"
    assert_equal "$(git rev-parse HEAD)" "$(git rev-parse origin/master)"
    assert_equal "$(cat file)" new
    assert_equal "$(git log -1 --format=%s "$(git for-each-ref --format='%(refname)' refs/heads/backup/)")" old
}

@test "git-sync-branch.sh: keeps uncommitted edits in submodules, even with submodule.recurse" {
    repo child
    repo super
    git -C super submodule add -q "$PWD/child" child
    git -C super commit -q -m "add child"
    git clone -q --recurse-submodules super work
    commit super v2
    cd work || return
    git config submodule.recurse true
    echo v2 > file # identical to the upstream's, so the checkout gets forced
    echo mine >> child/file

    run "$SCRIPTS/git-sync-branch.sh"
    assert_success
    assert_equal "$(git rev-parse HEAD)" "$(git rev-parse origin/master)"
    assert_equal "$(tail -n 1 child/file)" mine
}

@test "git-sync-branch.sh: refuses when a submodule has commits no branch or tag has" {
    repo child
    repo super
    git -C super submodule add -q "$PWD/child" child
    git -C super commit -q -m "add child"
    git clone -q --recurse-submodules super work
    cd work || return
    commit child mine
    local mine
    mine=$(git -C child rev-parse HEAD)

    run "$SCRIPTS/git-sync-branch.sh"
    assert_failure 1
    assert_output --partial "Submodule child has commits no branch or tag has"
    assert_equal "$(git -C child rev-parse HEAD)" "$mine"
}

@test "git-sync-branch.sh: rejects unknown options" {
    run "$SCRIPTS/git-sync-branch.sh" --bogus
    assert_failure
    assert_output --partial "Unknown option: --bogus"
}
