#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage:
  git-dir-identity.sh [-p NAME] [--name NAME] [--email EMAIL] [--ssh-key FILE]
                      [--host HOST] [-n|--dry-run] [dir...]
  git-dir-identity.sh [-p NAME] -s|--status [dir...]
  git-dir-identity.sh [-p NAME] -c|--check [dir...]
  git-dir-identity.sh [-p NAME] [-n|--dry-run] --remove

Gives every git repository under the given directories (recursively) an
identity of its own, a "profile": user name / email and optionally an SSH key
to pull / push / sign commits with. E.g. a private GitHub account on a machine
where the company account or any other main account is configured globally.

The profile is a plain git config file,
  ${XDG_CONFIG_HOME:-~/.config}/git/identities/NAME.gitconfig,
included by one includeIf "gitdir:<dir>/" entry per directory, kept at the end
of the global git config. Only includeIf entries which include this profile
are ever added or removed. Global settings, other includeIf entries and the
repositories' own settings (git config --local, which still wins) stay as they
are.

The directories given become the complete list of the profile: entries of
directories not given anymore are removed, nothing is written when everything
is in place already. The first of these sources which gives any wins:
  1. dir arguments
  2. GIT_DIR_IDENTITY_DIRS, directories separated by ':' or new lines
  3. identity.dir values of the profile (the list of the last run)
Symlinks and ~ are resolved, directories on Windows drives in WSL (/mnt/c/...)
match case-insensitively, directories which do not exist yet are fine.

With --ssh-key, HOST remotes (https://HOST/..., git@HOST:..., ssh://git@HOST/...)
are rewritten (url.<base>.insteadOf) to the SSH host HOST-NAME, e.g.
github-private, which offers this key only. That host is appended to
~/.ssh/config unless it is defined with this key already. For github.com,
GitHub's host keys (api.github.com/meta) are added to ~/.ssh/known_hosts when
missing. The key signs commits too, whenever commit.gpgsign is on.
Adding the public key to the HOST account is up to you (it differs per host),
--check tells where when HOST refuses the key.
HTTPS credentials of HOST are kept in a store of the profile's own
(~/.git-credentials-NAME), never mixed up with the global ones.

Options:
  -p, --profile NAME  Profile name, default: GIT_DIR_IDENTITY_PROFILE or private.
      --name NAME     user.name of the profile.
      --email EMAIL   user.email of the profile.
      --ssh-key FILE  Private SSH key for HOST, its .pub is the signing key.
      --host HOST     Git host of the SSH key and the HTTPS credentials,
                      default: github.com.
  -s, --status        Print the profile, its directories, name / email of the
                      repositories in them (up to 3 levels deep) and the
                      account HOST authenticates the SSH key as.
  -c, --check         --status which also checks, without prompting for anything
                      and changing nothing: the SSH key logs in to HOST, as the
                      account of the email when it is a GitHub noreply one;
                      every repository has the profile's email and reads its
                      first remote (git ls-remote). No repository is needed for
                      the SSH part. Exits with 1 on any problem.
      --remove       Remove the includeIf entries of the profile. The profile
                      and the SSH host stay, a run without --remove restores.
  -n, --dry-run       Print the changes instead of making them.

Options are remembered in the profile, a later run without them re-applies
the profile as it is (e.g. on another machine, with the profile copied over).

Examples:
  # 1. preview: private GitHub account jdoe in ~/src/private and ~/src/oss
  #    (recursively), the global identity everywhere else
  git-dir-identity.sh --dry-run --name jdoe \
      --email 12345678+jdoe@users.noreply.github.com \
      --ssh-key ~/.ssh/id_ed25519_jdoe ~/src/private ~/src/oss

  # 2. apply it: the same without --dry-run
  git-dir-identity.sh --name jdoe \
      --email 12345678+jdoe@users.noreply.github.com \
      --ssh-key ~/.ssh/id_ed25519_jdoe ~/src/private ~/src/oss

  # 3. re-apply as remembered in the profile, writes nothing when all is in place
  git-dir-identity.sh

  # 4. does it work? (add ~/.ssh/id_ed25519_jdoe.pub to the account first,
  #    as an authentication and as a signing key)
  git-dir-identity.sh --check

  # ~/src/oss becomes the only folder of the profile, ~/src/private loses it
  GIT_DIR_IDENTITY_DIRS=~/src/oss git-dir-identity.sh

  # another machine: copy the key and ~/.config/git/identities/private.gitconfig
  # over, then re-apply it as it is
  git-dir-identity.sh

  # a second profile, for another host
  git-dir-identity.sh -p work --name jdoe --email jdoe@example.com --host gitlab.com \
      --ssh-key ~/.ssh/id_ed25519_gitlab ~/src/gitlab

  # undo, the profile file stays (a plain run brings it back)
  git-dir-identity.sh --remove
EOF
}

log() {
    echo "== $*"
}

warn() {
    echo "WARNING: $*" >&2
}

die() {
    echo "ERROR: $*" >&2
    exit 1
}

value() {
    [[ -n "${2:-}" ]] || die "Missing value of $1"
    printf '%s' "$2"
}

PROFILE="${GIT_DIR_IDENTITY_PROFILE:-private}"
MODE=apply
DRY_RUN=0
OPT_NAME=""
OPT_EMAIL=""
OPT_KEY=""
OPT_HOST=""
DIRS=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h | --help)
            usage
            exit 0
            ;;
        -p | --profile)
            PROFILE=$(value "$@")
            shift
            ;;
        --name)
            OPT_NAME=$(value "$@")
            shift
            ;;
        --email)
            OPT_EMAIL=$(value "$@")
            shift
            ;;
        --ssh-key)
            OPT_KEY=$(value "$@")
            shift
            ;;
        --host)
            OPT_HOST=$(value "$@")
            shift
            ;;
        -s | --status)
            MODE=status
            ;;
        -c | --check)
            MODE=check
            ;;
        --remove)
            MODE=remove
            ;;
        -n | --dry-run)
            DRY_RUN=1
            ;;
        -*)
            usage
            die "Unknown option: $1"
            ;;
        *)
            DIRS+=("$1")
            ;;
    esac
    shift
done

[[ "$PROFILE" =~ ^[a-z0-9][a-z0-9_-]*$ ]] ||
    die "Profile name may consist of lower case letters, digits, '-' and '_' only: $PROFILE"
PROFILE_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/git/identities/$PROFILE.gitconfig"
SSH_CONFIG="$HOME/.ssh/config"

run() {
    if [[ "$DRY_RUN" == 1 ]]; then
        printf '[dry-run]'
        printf ' %q' "$@"
        echo
        return 0
    fi
    "$@"
}

contains() {
    local item="$1" e
    shift
    for e in "$@"; do
        if [[ "$e" == "$item" ]]; then return 0; fi
    done
    return 1
}

expand_tilde() {
    case "$1" in
        \~) printf '%s\n' "$HOME" ;;
        \~/*) printf '%s\n' "$HOME/${1:2}" ;;
        *) printf '%s\n' "$1" ;;
    esac
}

tilde() {
    if [[ "$1" == "$HOME"/* ]]; then
        printf '%s/%s\n' '~' "${1#"$HOME"/}"
    else
        printf '%s\n' "$1"
    fi
}

abspath() {
    realpath -m -- "$(expand_tilde "$1")"
}

is_wsl() {
    [[ -n "${WSL_DISTRO_NAME:-}" ]] || grep -qi microsoft /proc/sys/kernel/osrelease 2>/dev/null
}

# includeIf condition of a directory, the trailing slash makes it match recursively.
condition() {
    local dir="${1%/}/"
    if [[ "$dir" == /mnt/[a-z]/* ]] && is_wsl; then
        printf 'gitdir/i:%s\n' "$dir"
    else
        printf 'gitdir:%s\n' "$dir"
    fi
}

profile_get() {
    git config -f "$PROFILE_FILE" "$@" 2>/dev/null || true
}

ID_NAME="${OPT_NAME:-$(profile_get --get user.name)}"
ID_EMAIL="${OPT_EMAIL:-$(profile_get --get user.email)}"
HOST="${OPT_HOST:-$(profile_get --get identity.host)}"
HOST="${HOST:-github.com}"
HOST="${HOST,,}"
ALIAS="${HOST%%.*}-$PROFILE"
SSH_KEY="${OPT_KEY:-$(profile_get --get identity.sshKey)}"
if [[ -n "$SSH_KEY" ]]; then SSH_KEY=$(abspath "$SSH_KEY"); fi

if [[ ${#DIRS[@]} -eq 0 && -n "${GIT_DIR_IDENTITY_DIRS:-}" ]]; then
    mapfile -t DIRS < <(tr ':' '\n' <<< "$GIT_DIR_IDENTITY_DIRS")
fi
if [[ ${#DIRS[@]} -eq 0 ]]; then
    mapfile -t DIRS < <(profile_get --get-all identity.dir)
fi

WANTED=()
STORED=()
for dir in "${DIRS[@]}"; do
    [[ -n "$dir" ]] || continue
    dir=$(abspath "$dir")
    cond=$(condition "$dir")
    if contains "$cond" "${WANTED[@]}"; then continue; fi
    WANTED+=("$cond")
    STORED+=("$(tilde "$dir")")
done

# Sets the values of a profile key, writes nothing when they are in place already.
set_profile() {
    local key="$1" current value
    shift
    if current=$(git config -f "$PROFILE_FILE" --get-all "$key" 2>/dev/null); then
        [[ "$current" != "$(printf '%s\n' "$@")" ]] || return 0
        run git config -f "$PROFILE_FILE" --unset-all "$key"
    fi
    for value in "$@"; do
        run git config -f "$PROFILE_FILE" --add "$key" "$value"
    done
    log "Profile: set $key"
}

create_profile() {
    mkdir -p -- "${PROFILE_FILE%/*}"
    cat > "$PROFILE_FILE" <<EOF
# Git identity profile "$PROFILE" of git-dir-identity.sh (her_on-scripts-dev-env-setup), included by
# includeIf entries of the global git config. The script sets the keys it manages only,
# anything else added here stays.
EOF
}

write_profile() {
    local old_host signing_key
    old_host=$(profile_get --get identity.host)
    if [[ ! -f "$PROFILE_FILE" ]]; then
        log "Creating profile $PROFILE_FILE"
        run create_profile
    fi
    if [[ -n "$old_host" && "$old_host" != "$HOST" ]]; then
        run git config -f "$PROFILE_FILE" --remove-section "url.git@${old_host%%.*}-$PROFILE:" ||
            true
        run git config -f "$PROFILE_FILE" --remove-section "credential.https://$old_host" || true
    fi
    set_profile identity.host "$HOST"
    set_profile identity.dir "${STORED[@]}"
    set_profile user.name "$ID_NAME"
    set_profile user.email "$ID_EMAIL"
    # The empty value drops the global helpers, for HOST and in the profile's directories only.
    set_profile "credential.https://$HOST.helper" "" \
        "store --file $HOME/.git-credentials-$PROFILE"
    [[ -n "$SSH_KEY" ]] || return 0
    signing_key="$SSH_KEY"
    if [[ -f "$SSH_KEY.pub" ]]; then signing_key="$SSH_KEY.pub"; fi
    set_profile identity.sshKey "$(tilde "$SSH_KEY")"
    set_profile user.signingkey "$signing_key"
    set_profile gpg.format ssh
    set_profile "url.git@$ALIAS:.insteadOf" "https://$HOST/" "git@$HOST:" "ssh://git@$HOST/"
}

append_ssh_host() {
    local begin="# >>> git-dir-identity: $ALIAS" end="# <<< git-dir-identity: $ALIAS" rest
    if [[ ! -e "$SSH_CONFIG" ]]; then
        [[ -d "${SSH_CONFIG%/*}" ]] || mkdir -m 700 -- "${SSH_CONFIG%/*}"
        install -m 600 /dev/null "$SSH_CONFIG"
    elif grep -qxF -- "$begin" "$SSH_CONFIG"; then
        rest=$(awk -v b="$begin" -v e="$end" '$0 == b { s = 1 } !s { print } $0 == e { s = 0 }' \
            "$SSH_CONFIG")
        printf '%s\n' "$rest" > "$SSH_CONFIG"
    fi
    if [[ -s "$SSH_CONFIG" ]]; then echo >> "$SSH_CONFIG"; fi
    printf '%s\nHost %s\n    HostName %s\n    User git\n    IdentityFile %s\n    %s\n%s\n' \
        "$begin" "$ALIAS" "$HOST" "$(tilde "$SSH_KEY")" "IdentitiesOnly yes" "$end" \
        >> "$SSH_CONFIG"
}

ensure_ssh_host() {
    local resolved="" hostname identity only
    if [[ -f "$SSH_CONFIG" ]]; then
        resolved=$(ssh -G -F "$SSH_CONFIG" "$ALIAS" 2>/dev/null) || die "ssh -G $ALIAS failed"
    fi
    hostname=$(awk '$1 == "hostname" { print $2 }' <<< "$resolved")
    identity=$(awk '$1 == "identityfile" { print $2; exit }' <<< "$resolved")
    only=$(awk '$1 == "identitiesonly" { print $2 }' <<< "$resolved")
    if [[ "$hostname" == "$HOST" && -n "$identity" && "$(abspath "$identity")" == "$SSH_KEY" &&
        "$only" == yes ]]; then
        return 0
    fi
    if [[ -n "$hostname" && "$hostname" != "$ALIAS" ]] &&
        ! grep -qxF -- "# >>> git-dir-identity: $ALIAS" "$SSH_CONFIG"; then
        die "SSH host $ALIAS is defined in $SSH_CONFIG already, with another host or key." \
            "Fix it there or use another profile name."
    fi
    log "Adding SSH host $ALIAS ($HOST, key $(tilde "$SSH_KEY")) to $SSH_CONFIG"
    run append_ssh_host
}

add_github_host_keys() {
    local meta="" keys
    if command -v curl > /dev/null; then
        meta=$(curl -fsSL https://api.github.com/meta 2>/dev/null) || true
    elif command -v wget > /dev/null; then
        meta=$(wget -qO- https://api.github.com/meta 2>/dev/null) || true
    fi
    keys=$(grep -oE '"(ssh-ed25519|ecdsa-sha2-nistp256|ssh-rsa) [A-Za-z0-9+/=]+"' <<< "$meta" |
        tr -d '"') || true
    if [[ -z "$keys" ]]; then
        warn "Could not get GitHub's host keys, the first SSH connection asks to trust github.com."
        return 0
    fi
    [[ -d "$HOME/.ssh" ]] || mkdir -m 700 -- "$HOME/.ssh"
    mapfile -t keys <<< "$keys"
    printf 'github.com %s\n' "${keys[@]}" >> "$HOME/.ssh/known_hosts"
}

ensure_known_hosts() {
    [[ "$HOST" == github.com ]] || return 0
    if ssh-keygen -F github.com -f "$HOME/.ssh/known_hosts" > /dev/null 2>&1; then return 0; fi
    log "Adding GitHub's SSH host keys to ~/.ssh/known_hosts"
    run add_github_host_keys
}

# KEYS / VALUES: the global config in file order. CURRENT: conditions of the includeIf entries
# including the profile.
load_global() {
    local entry i cond
    KEYS=()
    VALUES=()
    CURRENT=()
    while IFS= read -r -d '' entry; do
        KEYS+=("${entry%%$'\n'*}")
        if [[ "$entry" == *$'\n'* ]]; then VALUES+=("${entry#*$'\n'}"); else VALUES+=(""); fi
    done < <(git config --global --null --list 2>/dev/null || true)
    for i in "${!KEYS[@]}"; do
        if is_ours "$i"; then
            cond="${KEYS[i]#includeif.}"
            CURRENT+=("${cond%.path}")
        fi
    done
}

is_ours() {
    [[ "${KEYS[$1]}" == includeif.gitdir*.path &&
        "$(expand_tilde "${VALUES[$1]}")" == "$PROFILE_FILE" ]]
}

# True when the profile's entries are the wanted ones, in order, at the end of the global config.
in_place() {
    local n=${#WANTED[@]} total=${#KEYS[@]} i
    [[ ${#CURRENT[@]} -eq "$n" && "$total" -ge "$n" ]] || return 1
    for ((i = 0; i < n; i++)); do
        [[ "${KEYS[total - n + i]}" == "includeif.${WANTED[i]}.path" ]] || return 1
        is_ours $((total - n + i)) || return 1
    done
}

remove_include() {
    local cond="$1" i name others=0 pattern
    for i in "${!KEYS[@]}"; do
        [[ "${KEYS[i]}" == "includeif.$cond."* ]] || continue
        name="${KEYS[i]#"includeif.$cond."}"
        if [[ "$name" != *[./]* ]] && ! is_ours "$i"; then others=1; fi
    done
    if [[ "$others" == 0 ]]; then
        run git config --global --remove-section "includeIf.$cond"
    else
        pattern="^($(regex_escape "$PROFILE_FILE")|$(regex_escape "$(tilde "$PROFILE_FILE")"))\$"
        run git config --global --unset-all "includeIf.$cond.path" "$pattern"
    fi
}

regex_escape() {
    sed 's/[][\.*^$+?(){}|/]/\\&/g' <<< "$1"
}

sync_includes() {
    local cond removed=()
    load_global
    if in_place; then
        log "includeIf entries of profile $PROFILE are in place already"
        return 0
    fi
    for cond in "${CURRENT[@]}"; do
        if contains "$cond" "${removed[@]}"; then continue; fi
        removed+=("$cond")
        remove_include "$cond"
        contains "$cond" "${WANTED[@]}" || log "Removed includeIf \"$cond\""
    done
    for cond in "${WANTED[@]}"; do
        run git config --global --add "includeIf.$cond.path" "$PROFILE_FILE"
        if contains "$cond" "${CURRENT[@]}"; then
            log "Kept includeIf \"$cond\" (re-written at the end)"
        else
            log "Added includeIf \"$cond\""
        fi
    done
}

problem() {
    PROBLEMS=$((PROBLEMS + 1))
    echo "      FAIL: $*"
}

# Login of a GitHub noreply email (12345678+login@users.noreply.github.com), if it is one.
github_login() {
    if [[ "$1" =~ ^([0-9]+\+)?([^@]+)@users\.noreply\.github\.com$ ]]; then
        printf '%s\n' "${BASH_REMATCH[2]}"
    fi
}

# Adding the public key to the account differs per host (and needs its API / CLI), so the
# script only tells where to add it.
key_hint() {
    local url="the SSH keys page of your $HOST account settings"
    case "$HOST" in
        github.com) url="https://github.com/settings/ssh/new" ;;
        gitlab.com) url="https://gitlab.com/-/user_settings/ssh_keys" ;;
        bitbucket.org) url="https://bitbucket.org/account/settings/ssh-keys/" ;;
    esac
    echo "      The key is not added to the account yet. Add it at $url,"
    echo "      also for signing (GitHub: a second entry of key type Signing Key, GitLab: usage"
    echo "      type Authentication & Signing), otherwise signed commits show as unverified:"
    if [[ -f "$SSH_KEY.pub" ]]; then echo "        $(cat -- "$SSH_KEY.pub")"; fi
    if [[ "$HOST" == github.com ]] && command -v gh > /dev/null; then
        echo "      Or with gh logged in as that account"
        echo "      (gh auth login -s admin:public_key,admin:ssh_signing_key):"
        echo "        gh ssh-key add $(tilde "$SSH_KEY").pub --type authentication"
        echo "        gh ssh-key add $(tilde "$SSH_KEY").pub --type signing"
    fi
}

ssh_login() {
    local out rc=0 login account lines
    out=$(ssh -T -o BatchMode=yes -o ConnectTimeout=10 "git@$ALIAS" < /dev/null 2>&1) || rc=$?
    mapfile -t lines <<< "$out"
    printf '    %s\n' "${lines[@]}"
    [[ "$MODE" == check ]] || return 0
    if [[ "$rc" == 255 ]]; then
        problem "SSH login to $HOST failed."
        if [[ "$out" == *"Permission denied (publickey)"* ]]; then key_hint; fi
        return 0
    fi
    login=$(github_login "$ID_EMAIL")
    account=$(sed -n 's/^Hi \([^!]*\)!.*/\1/p' <<< "$out")
    if [[ -n "$login" && -n "$account" && "${account,,}" != "${login,,}" ]]; then
        problem "The key logs in as $account, but $ID_EMAIL belongs to $login."
    fi
}

read_remote() {
    local remote url err
    remote=$(git -C "$1" remote)
    remote="${remote%%$'\n'*}"
    if git -C "$1" remote get-url origin > /dev/null 2>&1; then remote=origin; fi
    if [[ -z "$remote" ]]; then
        echo "      (no remote)"
        return 0
    fi
    url=$(git -C "$1" ls-remote --get-url "$remote" | sed -E 's#//[^/@]*@#//#')
    if err=$(git -C "$1" ls-remote --heads "$remote" 2>&1 > /dev/null); then
        echo "      ok: $remote $url"
    else
        problem "$remote $url: ${err%%$'\n'*}"
    fi
}

print_repos() {
    local dir="$1" repo rel email note found=0
    if [[ ! -d "$dir" ]]; then
        echo "    (does not exist)"
        return 0
    fi
    while IFS= read -r repo; do
        found=1
        rel="${repo#"$dir"}"
        rel="${rel#/}"
        email=$(git -C "$repo" config user.email || true)
        note=""
        if git -C "$repo" config --local --get user.email > /dev/null; then
            note="  (own user.email in git config --local wins)"
        fi
        printf '    %s  %s <%s>%s\n' "${rel:-.}" "$(git -C "$repo" config user.name || true)" \
            "$email" "$note"
        [[ "$MODE" == check ]] || continue
        if [[ "$email" != "$ID_EMAIL" ]]; then problem "user.email is not the profile's one"; fi
        read_remote "$repo"
    done < <(find "$dir" -mindepth 1 -maxdepth 4 -name .git -prune -printf '%h\n' | sort)
    if [[ "$found" == 0 ]]; then echo "    (no repositories)"; fi
}

status() {
    local cond dir state shown=()
    [[ -f "$PROFILE_FILE" ]] || die "Profile $PROFILE does not exist: $PROFILE_FILE"
    if [[ "$MODE" == check ]]; then
        # Nothing may wait for a password or passphrase nobody types in.
        export GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never
        export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o BatchMode=yes -o ConnectTimeout=10}"
    fi
    load_global
    log "Profile $PROFILE: $PROFILE_FILE"
    log "Identity: $ID_NAME <$ID_EMAIL>"
    if [[ -n "$SSH_KEY" ]]; then
        log "SSH: $HOST remotes go through host $ALIAS, key $(tilde "$SSH_KEY"):"
        ssh_login
    fi
    for cond in "${WANTED[@]}" "${CURRENT[@]}"; do
        if contains "$cond" "${shown[@]}"; then continue; fi
        shown+=("$cond")
        state="applied"
        if ! contains "$cond" "${CURRENT[@]}"; then
            state="NOT applied"
        elif ! contains "$cond" "${WANTED[@]}"; then
            state="applied, not in the profile's list anymore"
        fi
        dir="${cond#gitdir:}"
        dir="${dir#gitdir/i:}"
        dir="${dir%/}"
        log "${dir:-/} ($state)"
        if [[ "$MODE" == check && "$state" == "NOT applied" ]]; then
            problem "Not applied, run the script without --check."
        fi
        print_repos "${dir:-/}"
    done
}

remove() {
    local cond removed=()
    load_global
    for cond in "${CURRENT[@]}"; do
        if contains "$cond" "${removed[@]}"; then continue; fi
        removed+=("$cond")
        remove_include "$cond"
        log "Removed includeIf \"$cond\""
    done
    [[ ${#removed[@]} -gt 0 ]] || log "No includeIf entries of profile $PROFILE"
}

apply() {
    local dir
    [[ -n "$ID_NAME" && -n "$ID_EMAIL" ]] ||
        die "Profile $PROFILE has no name / email yet, give --name and --email."
    [[ ${#WANTED[@]} -gt 0 ]] || die "No directories given, see --help."
    if [[ -n "$SSH_KEY" && ! -f "$SSH_KEY" ]]; then
        die "SSH key not found: $SSH_KEY. Create one with:" \
            "ssh-keygen -t ed25519 -C '$ID_EMAIL' -f $(tilde "$SSH_KEY")"
    fi
    for dir in "${STORED[@]}"; do
        if [[ ! -d "$(expand_tilde "$dir")" ]]; then
            warn "$dir does not exist yet, the profile applies once it does."
        fi
    done
    write_profile
    if [[ -n "$SSH_KEY" ]]; then
        ensure_ssh_host
        ensure_known_hosts
    fi
    sync_includes
}

PROBLEMS=0
case "$MODE" in
    apply) apply ;;
    status | check) status ;;
    remove) remove ;;
esac
if [[ "$DRY_RUN" == 1 ]]; then log "Dry run, nothing changed."; fi
if [[ "$MODE" == check ]]; then
    [[ "$PROBLEMS" == 0 ]] || die "$PROBLEMS problem(s) found."
    log "All checks passed."
fi
