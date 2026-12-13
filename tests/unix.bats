#!/usr/bin/env bats

setup() {
    load bats/bats-support/load
    load bats/bats-assert/load

    PERMS="$BATS_TEST_DIRNAME/../scripts/unix/perms.sh"
    WRAP_STDERR="$BATS_TEST_DIRNAME/../scripts/unix/wrap-stderr.sh"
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
