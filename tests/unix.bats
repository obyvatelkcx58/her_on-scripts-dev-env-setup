#!/usr/bin/env bats

setup() {
    load bats/bats-support/load
    load bats/bats-assert/load

    PERMS="$BATS_TEST_DIRNAME/../scripts/unix/perms.sh"
    WRAP_STDERR="$BATS_TEST_DIRNAME/../scripts/unix/wrap-stderr.sh"
    MAKE_HELP="$BATS_TEST_DIRNAME/../scripts/unix/make-help.sh"
}

@test "make-help.sh: lists the documented targets sorted by name, in any locale" {
    cd "$BATS_TEST_TMPDIR" || return
    printf '%s\n' \
        'zeta: iso ## Last' \
        'iso-yocto: deps ## One flavour' \
        'iso: ## Every flavour' \
        'B: ## Upper case' \
        'a_b: ## Underscore' \
        'a-b: ## Dash' \
        '.PHONY: iso' \
        'undocumented: iso' > Makefile

    local expected=$'Available commands in sorted order:\nB\na-b\na_b\niso\niso-yocto\nzeta'
    local locale
    for locale in C C.UTF-8 en_US.UTF-8; do
        LC_ALL=$locale run bash -c '"$1" 2> /dev/null | awk "NR == 1 { print; next } { print \$1 }"' _ "$MAKE_HELP"
        assert_success
        assert_output "$expected"
    done
}

@test "make-help.sh: no line is wider than the terminal, wrapped lines start below the description" {
    cd "$BATS_TEST_TMPDIR" || return
    printf '%s\n' \
        'build: ## Build the thing, which takes a while, and then a second sentence that is here to be wrapped, and a third one' \
        'clean: ## Remove it' > other.mk

    COLUMNS=80 run "$MAKE_HELP" other.mk
    assert_success
    assert_line --index 1 "build                          Build the thing, which takes a while, and then a"
    assert_line --index 2 "                               second sentence that is here to be wrapped, and"
    assert_line --index 3 "                               a third one"
    assert_line --index 4 "clean                          Remove it"
    local line
    for line in "${lines[@]}"; do
        assert [ "${#line}" -le 80 ]
        refute_regex "$line" ' $'
    done
}

@test "perms.sh: fixes scripts but leaves submodules and nested repositories untouched" {
    command -v dos2unix > /dev/null || skip "dos2unix is not installed"
    cd "$BATS_TEST_TMPDIR" || return
    mkdir -p .git sub vendor/.git
    echo "gitdir: ../.git/modules/sub" > sub/.git
    printf 'echo own\r\n' > own.sh
    printf 'print()\r\n' > sub/lib.py
    printf 'echo vendor\r\n' > vendor/lib.sh

    run "$PERMS" --use-cwd
    assert_success
    assert [ -x own.sh ]
    assert_equal "$(cat own.sh)" "echo own"
    refute [ -x sub/lib.py ]
    assert_equal "$(cat sub/lib.py)" $'print()\r'
    refute [ -x vendor/lib.sh ]
    assert_equal "$(cat vendor/lib.sh)" $'echo vendor\r'
}

@test "wrap-stderr.sh: passes output and exit code of a successful command through" {
    run "$WRAP_STDERR" bash -c 'echo out; echo err >&2'
    assert_success
    assert_line out
    assert_line err
    refute_output --partial "Command failed"
}

@test "wrap-stderr.sh: keeps the exit code of a failed command and repeats its stderr" {
    run "$WRAP_STDERR" bash -c 'echo out; echo err >&2; exit 3'
    assert_failure 3
    assert_output --partial $'Command failed with exit code 3\n--- Last stderr lines ---\nerr'
}

@test "wrap-stderr.sh: repeats only the last TAIL_N stderr lines" {
    TAIL_N=2 run "$WRAP_STDERR" bash -c 'printf "%s\n" e1 e2 e3 >&2; exit 1'
    assert_failure 1
    assert_output --partial $'--- Last stderr lines ---\ne2\ne3'
}
