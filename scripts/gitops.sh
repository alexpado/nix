#!/usr/bin/env bash
set -euo pipefail

STATE=/var/lib/gitops
ENROLLMENT=/etc/gitops
CURRENT=/run/current-system
PROFILE=/nix/var/nix/profiles/system
BOOT_ID=/proc/sys/kernel/random/boot_id

fail() {
    printf '%s\n' "$*" >&2
    return 1
}

run() {
    # Keep the lock in the deployment shell, including during activation,
    # without passing it to Git, GnuPG, or any activation children.
    if [[ -v deployment_lock ]]; then
        "$@" {deployment_lock}>&-
    else
        "$@"
    fi
}

read_state() {
    local file=$STATE/$1
    if [[ ! -e $file ]]; then
        printf '{}\n'
    else
        jq -Rsec --arg format state -f "$JSON_READER" < "$file"
    fi
}

write_state() {
    local name=$1 data=$2 temporary
    temporary=$(mktemp -- "$STATE/.${name}.XXXXXXXX") || return
    if printf '%s\n' "$data" > "$temporary" && mv -fT -- "$temporary" "$STATE/$name"; then
        return 0
    fi
    rm -f -- "$temporary"
    return 1
}

record() {
    local status=$1 details=$2 now event
    now=$(date +%s) || return
    event=$(jq -c --arg status "$status" --argjson time "$now" \
        '. + {status: $status, time: $time}' <<< "$details") || return
    printf '%s\n' "$event" || return
    write_state result.json "$event"
}

write_attempt() {
    local attempt
    attempt=$(jq -cn --arg branch "$1" --arg revision "$2" '{$branch, $revision}') || return
    write_state attempt.json "$attempt"
}

verify() {
    local repo=$1 kind=$2 ref=$3 trusted=$4 home=$5 output line signature=
    local -a fields
    output=$(GNUPGHOME=$home run git -C "$repo" "verify-$kind" --raw "$ref" 2>&1 >/dev/null) ||
        { fail "Could not verify $kind signature"; return 1; }
    while IFS= read -r line; do
        case "$line" in
            '[GNUPG:] VALIDSIG '*)
                [[ -z $signature ]] || { fail "Untrusted $kind signer"; return 1; }
                read -r -a fields <<< "$line"
                # The last field identifies the primary key even for a signing subkey.
                signature=${fields[-1]}
                ;;
            '[GNUPG:] EXPKEYSIG '*|'[GNUPG:] EXPSIG '*|'[GNUPG:] REVKEYSIG '*|'[GNUPG:] BADSIG '*|'[GNUPG:] ERRSIG '*)
                fail 'Invalid or expired signature'
                return 1
                ;;
        esac
    done <<< "$output"
    if ! jq -e --arg signature "$signature" 'index($signature) != null' <<< "$trusted" > /dev/null; then
        fail "Untrusted $kind signer"
        return 1
    fi
    printf '%s\n' "$signature"
}

authorize() (
    local repo=$1 cfg=$2 branch=$3 revision=$4
    shift 4
    local home direct trusted author tag ref approver headers
    home=$(mktemp -d) || return
    trap 'rm -rf -- "$home"' EXIT
    run gpg --homedir "$home" --batch --no-autostart --import "$ENROLLMENT/trusted.asc" > /dev/null || return
    direct=$(jq -c '.directApprovers' <<< "$cfg") || return
    trusted=$(jq -c '.trustedSigners + .directApprovers' <<< "$cfg") || return
    author=$(verify "$repo" commit "$revision" "$trusted" "$home") || return
    if [[ $branch == main ]] && ! jq -e --arg author "$author" 'index($author) != null' <<< "$direct" > /dev/null; then
        tag="promote-$revision"
        ref="refs/tags/$tag"
        run "$@" "$ref:$ref" > /dev/null || return
        trusted=$(jq -c '.approvers' <<< "$cfg") || return
        approver=$(verify "$repo" tag "$ref" "$trusted" "$home") || return
        headers=$(run git -C "$repo" cat-file tag "$ref" | sed -n '1,3p') || return
        [[ $author != "$approver" && $headers == "object $revision"$'\n'"type commit"$'\n'"tag $tag" ]] ||
            fail 'Promotion does not approve this exact revision'
    fi
)

hardware_input() {
    local repo=$1 names=$2 name input dest sum
    while IFS= read -r name; do
        [[ $name =~ ^[a-zA-Z0-9_-]+\.nix$ ]] || { fail 'Invalid hardware file name'; return 1; }
        input=$ENROLLMENT/hardware/$name
        dest=$repo/hardware/$name
        [[ ! -L $dest && ! -L $input ]] || { fail 'Invalid hardware path'; return 1; }
        if [[ -e $input ]]; then
            [[ ! -e $dest && -f $input ]] || { fail "Ambiguous hardware file $name"; return 1; }
            cp -- "$input" "$dest" || return
            run git -C "$repo" add -- "$dest" > /dev/null || return
        fi
        [[ -f $dest && -s $dest ]] || { fail "Missing hardware file $name"; return 1; }
        sum=$(sha256sum < "$dest") || return
        # Identity hashes name + NUL + the raw 32-byte digest, in policy order.
        printf '%s\0' "$name" || return
        printf '%s' "${sum%% *}" | xxd -r -p || return
    done <<< "$names"
}

checkout() {
    local repo=$1 cfg=$2 branch=$3 requested=$4 source revision name names digest
    local log_fd=${5:-2}
    local -a fetch
    [[ $branch == main || $branch == testing ]] || { fail 'Invalid deployment branch'; return 1; }
    if [[ ! $requested =~ ^[0-9a-f]{40}$ && ! ( $branch == main && $requested == latest ) ]]; then
        fail 'Expected an exact commit ID for a manual test'
        return 1
    fi
    source=$(jq -er --arg branch "$branch" '
        (if $branch == "main" then .repository else .testingRepository end)
        | strings | select(test("\\Ahttps://github\\.com/[a-zA-Z0-9_-]+/[a-zA-Z0-9_.-]+\\.git\\z"))
    ' <<< "$cfg") || { fail 'Invalid or disabled deployment source'; return 1; }
    run git init -q -- "$repo" || return
    fetch=(git -C "$repo" -c http.followRedirects=false fetch -q --no-tags --depth=1 "$source")
    run "${fetch[@]}" "refs/heads/$branch" > /dev/null || return
    revision=$(run git -C "$repo" rev-parse --verify 'FETCH_HEAD^{commit}') || return
    write_attempt "$branch" "$revision" || return
    printf 'Fetched %s at %s\n' "$branch" "$revision" >&"$log_fd"
    [[ $requested == latest || $requested == "$revision" ]] ||
        { fail 'Requested revision is not the branch tip'; return 1; }
    authorize "$repo" "$cfg" "$branch" "$revision" "${fetch[@]}" || return
    run git -C "$repo" checkout --detach -q "$revision" || return
    for name in flake.nix flake.lock; do
        [[ -f $repo/$name && ! -L $repo/$name ]] || { fail "Missing committed $name"; return 1; }
    done
    [[ ! -L $repo/hardware ]] || { fail 'Invalid hardware directory'; return 1; }
    mkdir -p -- "$repo/hardware" || return
    names=$(jq -er '.hardwareFiles[]' <<< "$cfg") || return
    digest=$(hardware_input "$repo" "$names" | sha256sum) || return
    jq -cn --arg branch "$branch" --arg revision "$revision" --arg hardware "${digest%% *}" \
        '{$branch, $revision, $hardware}'
}

build() (
    local repo=$1 target=$2 config=".#nixosConfigurations.$2.config" hostname
    local -a flags=(--no-update-lock-file --no-write-lock-file)
    cd -- "$repo" || return
    hostname=$(run nix eval "${flags[@]}" --raw "$config.networking.hostName") || return
    [[ $hostname == "$target" ]] || { fail 'Wrong host configuration'; return 1; }
    run nix build "${flags[@]}" --out-link "$STATE/candidate" "$config.system.build.toplevel" > /dev/null || return
    realpath -e -- "$STATE/candidate"
)

activate() {
    local system=$1 action=$2
    if [[ $action != test ]]; then
        run nix-env --profile "$PROFILE" --set "$system" > /dev/null || return
    fi
    run timeout --foreground --signal=KILL 600s "$system/bin/switch-to-configuration" "$action" > /dev/null
}

health() {
    local cfg=$1 candidate=$2 active units unit
    active=$(realpath -e -- "$CURRENT") || return
    [[ $active == "$candidate" ]] || { fail 'Unexpected running generation'; return 1; }
    units=$(jq -r '.healthUnits[]' <<< "$cfg") || return
    while IFS= read -r unit; do
        [[ -n $unit ]] || continue
        run systemctl is-active --quiet "$unit" || return
    done <<< "$units"
}

restore() {
    local state previous phase activation action=switch details selected active
    state=$(read_state deployment.json) || return
    previous=$(jq -er '.previous | strings | select(length > 0)' <<< "$state") ||
        { fail 'No managed generation to restore'; return 1; }
    phase=$(jq -er '.status' <<< "$state") || return
    activation=$(jq -r '.activation' <<< "$state") || return
    # Undo an unconfirmed test without touching the default boot entry.
    if [[ $phase == confirming ]]; then
        selected=$(realpath -m -- "$PROFILE") || return
        if [[ $selected == "$previous" ]]; then
            action='test'
        fi
    fi
    if [[ $action == switch && ( $phase == boot || $activation == boot ) ]]; then
        active=$(realpath -m -- "$CURRENT") || return
        if [[ $active == "$previous" ]]; then
            action=boot
        fi
    fi
    activate "$previous" "$action" || return
    write_state deployment.json '{}' || return
    details=$(jq -ec --arg restored "$previous" '{branch, revision, $restored}' <<< "$state") || return
    record rolled-back "$details"
}

boot_id() {
    cat -- "$BOOT_ID"
}

apply() (
    local cfg=$1 launcher=$2 branch=$3 requested=$4 old=$5
    local repo identity same=false phase previous selected candidate target activation confirmation state boot
    local token seconds now action log_fd
    write_attempt "$branch" "$requested" || return
    phase=$(jq -r '.status' <<< "$old") || return
    [[ $phase != confirming ]] || { fail 'A test is awaiting confirmation'; return 1; }
    [[ $phase != activating ]] || { fail 'An interrupted activation requires rollback'; return 1; }
    repo=$(mktemp -d -- "$STATE/checkout.XXXXXXXX") || return
    trap 'rm -rf -- "$repo"' EXIT
    exec {log_fd}>&1 || return
    identity=$(checkout "$repo" "$cfg" "$branch" "$requested" "$log_fd") || return
    exec {log_fd}>&-
    if jq -e --argjson new "$identity" '.revision == $new.revision and .hardware == $new.hardware' \
        <<< "$old" > /dev/null; then
        same=true
    fi
    if [[ $phase == boot ]]; then
        selected=$(realpath -m -- "$PROFILE") || return
        jq -e --arg selected "$selected" '.candidate == $selected' <<< "$old" > /dev/null ||
            { fail 'Boot selection changed'; return 1; }
        [[ $same == true ]] || { fail 'Verify or roll back the pending boot first'; return 1; }
        return 0
    fi
    previous=$(realpath -e -- "$CURRENT") || return
    selected=$(realpath -e -- "$PROFILE") || return
    [[ $selected == "$previous" ]] || { fail 'Running and boot profiles differ'; return 1; }
    if [[ $same == true ]] && jq -e --arg previous "$previous" '.candidate == $previous' <<< "$old" > /dev/null; then
        record unchanged "$identity"
        return
    fi
    target=$(jq -er '.target' <<< "$cfg") || return
    candidate=$(build "$repo" "$target") || return
    rm -rf -- "$repo" || return
    trap - EXIT

    activation=$(jq -er '.activation' <<< "$cfg") || return
    confirmation=$(jq -r '.requireConfirmation' <<< "$cfg") || return
    boot=$(boot_id) || return
    state=$(jq -c --arg previous "$previous" --arg candidate "$candidate" \
        --arg bootId "$boot" --arg activation "$activation" \
        '. + {$previous, $candidate, $bootId, $activation, status: "activating"}' <<< "$identity") || return
    run nix-env --profile "${PROFILE%/*}/gitops-previous" --set "$previous" > /dev/null || return
    action=$activation
    if [[ $confirmation == true ]]; then
        IFS= read -r token < /proc/sys/kernel/random/uuid || return
        token=${token//-/}
        seconds=$(jq -er '.confirmSeconds' <<< "$cfg") || return
        now=$(run "$SSH_CLOCK" boottime) || return
        state=$(jq -c --arg token "$token" --argjson now "$now" --argjson seconds "$seconds" \
            '. + {$token, status: "confirming", deadline: ($now + $seconds)}' <<< "$state") || return
        # Keep the old launcher alive even if the candidate removes SSH.
        run systemd-run "--unit=gitops-expire-$token" --timer-property=AccuracySec=1s \
            "--on-active=${seconds}s" "$launcher" expire "$token" > /dev/null || return
        action='test'
    fi
    write_state deployment.json "$state" || return
    if ! finish_activation "$cfg" "$candidate" "$action" "$activation" "$state"; then
        restore
        return 1
    fi
)

finish_activation() {
    local cfg=$1 candidate=$2 action=$3 activation=$4 state=$5 now status=$4
    activate "$candidate" "$action" || return
    if [[ $activation == switch ]]; then
        health "$cfg" "$candidate" || return
    fi
    if [[ $action == test ]]; then
        now=$(run "$SSH_CLOCK" boottime) || return
        state=$(jq -c --argjson ready "$now" '. + {$ready}' <<< "$state") || return
        status=confirming
    else
        state=$(jq -c --arg status "$status" '.status = $status' <<< "$state") || return
    fi
    write_state deployment.json "$state" || return
    record "$status" "$state"
}

confirm() {
    local cfg=$1 state=$2 revision=$3 boot timing deadline ready candidate
    boot=$(boot_id) || return
    if ! timing=$(jq -er --arg revision "$revision" --arg boot "$boot" '
        select(.status == "confirming" and .revision == $revision and .bootId == $boot
               and (.deadline | type) == "number" and (.ready | type) == "number")
        | [.deadline, .ready] | @tsv
    ' <<< "$state") ||
        ! IFS=$'\t' read -r deadline ready <<< "$timing" ||
        ! run "$SSH_CLOCK" fresh "$deadline" "$ready"; then
        fail 'Reconnect over SSH to confirm the pending revision'
        return 1
    fi
    candidate=$(jq -er '.candidate' <<< "$state") || return
    if ! health "$cfg" "$candidate" || ! activate "$candidate" boot; then
        restore
        return 1
    fi
    state=$(jq -c '. + {status: "switch", token: null}' <<< "$state") || return
    write_state deployment.json "$state" || return
    record switch "$state"
}

verify_boot() {
    local cfg=$1 state=$2 phase boot original_boot candidate details
    phase=$(jq -r '.status' <<< "$state") || return
    [[ $phase == boot || $phase == confirming ]] || return 0
    boot=$(boot_id) || return
    original_boot=$(jq -er '.bootId | strings' <<< "$state") || return
    if [[ $original_boot == "$boot" ]]; then
        return 0
    fi
    if [[ $phase == confirming ]]; then
        restore
        return
    fi
    candidate=$(jq -er '.candidate' <<< "$state") || return
    details=$(jq -ec '{branch, revision}' <<< "$state") || return
    if ! health "$cfg" "$candidate"; then
        record boot-unhealthy "$details"
        return 1
    fi
    state=$(jq -c '.status = "switch"' <<< "$state") || return
    write_state deployment.json "$state" || return
    record boot-verified "$details"
}

locked_main() {
    local cfg=$1 launcher=$2 action=$3 state attempt
    shift 3
    state=$(read_state deployment.json) || return
    case "$action" in
        apply)
            if ! apply "$cfg" "$launcher" "$1" "$2" "$state"; then
                attempt=$(read_state attempt.json) || return
                record failed "$attempt"
                return 1
            fi
            ;;
        confirm) confirm "$cfg" "$state" "$1" ;;
        restore) restore ;;
        expire)
            if jq -e --arg token "$1" '.token == $token' <<< "$state" > /dev/null; then
                restore
            fi
            ;;
        verify-boot) verify_boot "$cfg" "$state" ;;
    esac
}

with_deployment_lock() (
    local deployment_lock
    local -a lock_flags=(--exclusive)
    case "$3" in
        expire|verify-boot) ;;
        *) lock_flags+=(--nonblock) ;;
    esac
    exec {deployment_lock}>> "$STATE/lock" || return
    flock "${lock_flags[@]}" "$deployment_lock" || return
    locked_main "$@"
)

main() {
    local policy=$1 launcher=$2 action=${3:-} cfg revision
    shift 3 || return
    cfg=$(jq -Rsec --arg format state -f "$JSON_READER" < "$policy") || return
    if [[ $EUID != 0 ]] || ! jq -e '.enable == true' <<< "$cfg" > /dev/null; then
        fail 'Deployment disabled'
        return 1
    fi
    case "$action" in
        request|confirm)
            revision=$(head -n 1 | jq -Rser 'capture("\\A(?<revision>[0-9a-f]{40})\\n?\\z").revision') ||
                { fail 'Expected a full Git commit ID'; return 1; }
            if [[ $action == request ]]; then
                jq -e '.testingRepository | strings | length > 0' <<< "$cfg" > /dev/null ||
                    { fail 'Manual testing is disabled'; return 1; }
                systemctl start --no-block "gitops-testing@$revision.service" > /dev/null
                return
            fi
            set -- "$revision"
            ;;
        rollback)
            systemctl start --no-block gitops-rollback.service > /dev/null
            return
            ;;
        apply) [[ $# == 2 ]] || { fail 'Expected deployment branch and revision'; return 1; } ;;
        expire) [[ $# -ge 1 ]] || { fail 'Expected expiry token'; return 1; } ;;
    esac
    with_deployment_lock "$cfg" "$launcher" "$action" "$@"
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    umask 077
    SSH_CLOCK=$1
    JSON_READER=$2
    main "${@:3}"
fi
