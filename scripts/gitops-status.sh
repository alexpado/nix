#!/usr/bin/env bash
set -euo pipefail

STATE=/var/lib/gitops
RUNTIME=/run/gitops-status
CURRENT=/run/current-system
PROFILE=/nix/var/nix/profiles/system
BOOT_ID=/proc/sys/kernel/random/boot_id
REF=refs/heads/main

read_observation() {
    local data
    if data=$(jq -Rsc --arg format observation -f "$JSON_READER" 2>/dev/null < "$1"); then
        printf '%s\n' "$data"
    else
        printf '{}\n'
    fi
}

publish_observation() {
    local path=$1 mode=$2 data=$3 temporary
    temporary=$(mktemp -- "${path%/*}/.observation.XXXXXXXX") || return
    if printf '%s\n' "$data" > "$temporary" &&
        chmod "$mode" -- "$temporary" &&
        mv -fT -- "$temporary" "$path"; then
        return 0
    fi
    rm -f -- "$temporary"
    return 1
}

poll_main() {
    local filter=$1 repository=$2 cache=$3 url observed=null now
    if [[ $repository == null ]]; then
        printf '{}\n'
        return
    fi
    url=$(jq -er 'strings' <<< "$repository") || return

    # Keep stdout byte-for-byte, including trailing newlines, for validation.
    observed=$(
        set -o pipefail
        timeout --foreground --signal=KILL 15s git -c http.followRedirects=false ls-remote --exit-code \
            --refs "$url" "$REF" 2>/dev/null |
            jq -Rse 'capture("\\A(?<revision>[0-9a-f]{40})\\trefs/heads/main\\n?\\z").revision'
    ) || observed=null
    now=$(date +%s) || return
    if [[ $observed == null ]]; then
        printf '%s\n' 'Could not read the configured main ref' >&2
    fi
    jq -cn --arg operation poll --argjson repository "$repository" --argjson cache "$cache" \
        --argjson observed "$observed" --argjson now "$now" -f "$filter"
}

deployment_running() {
    local units
    if units=$(timeout --foreground --signal=KILL 5s systemctl list-units --no-legend --plain --no-pager \
        --state=activating,running 'gitops@*.service' 'gitops-testing@*.service' \
        gitops-rollback.service gitops-verify.service 'gitops-expire-*.service'); then
        if [[ $units == *[![:space:]]* ]]; then
            printf 'true\n'
        else
            printf 'false\n'
        fi
    else
        printf 'null\n'
    fi
}

observe() (
    local filter=$1 mode=$2 repository=$3 cache=$RUNTIME/remote.json
    local lock remote deployment result attempt current profile boot_id running changed_at now status
    local current_mtime profile_mtime

    if [[ $mode == poll ]]; then
        remote=$(read_observation "$cache") || return
        remote=$(poll_main "$filter" "$repository" "$remote") || return
        publish_observation "$cache" 600 "$remote" || return
    fi

    exec {lock}>> "$RUNTIME/lock" || return
    flock "$lock" || return
    current=$(realpath -e -- "$CURRENT" 2>/dev/null) || current=
    profile=$(realpath -e -- "$PROFILE" 2>/dev/null) || profile=
    remote=$(read_observation "$cache") || return
    deployment=$(read_observation "$STATE/deployment.json") || return
    result=$(read_observation "$STATE/result.json") || return
    attempt=$(read_observation "$STATE/attempt.json") || return
    IFS= read -r boot_id < "$BOOT_ID" || return
    running=$(deployment_running) || return
    current_mtime=$(stat -c %Y -- "$CURRENT" 2>/dev/null) || current_mtime=0
    profile_mtime=$(stat -c %Y -- "$PROFILE" 2>/dev/null) || profile_mtime=0
    changed_at=$((current_mtime > profile_mtime ? current_mtime : profile_mtime))
    now=$(date +%s) || return
    status=$(
        jq -cn --argjson repository "$repository" --argjson remote "$remote" \
            --argjson deployment "$deployment" --argjson result "$result" --argjson attempt "$attempt" \
            --arg current "$current" --arg profile "$profile" --arg boot_id "$boot_id" \
            --argjson running "$running" --argjson changed_at "$changed_at" --argjson now "$now" \
            '$ARGS.named | if .current == "" then .current = null else . end
                         | if .profile == "" then .profile = null else . end' |
            jq -c --arg operation status -f "$filter"
    ) || return
    publish_observation "$RUNTIME/status.json" 644 "$status"
)

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    umask 077
    JSON_READER=$1
    observe "${@:2}"
fi
