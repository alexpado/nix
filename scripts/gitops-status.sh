#!/usr/bin/env bash
set -euo pipefail

STATE=/var/lib/gitops
RUNTIME=/run/gitops-status
CURRENT=/run/current-system
PROFILE=/nix/var/nix/profiles/system
BOOT_ID=/proc/sys/kernel/random/boot_id
REF=refs/heads/main
HOST_NAME=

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

comparison_cache() {
    local cache
    if cache=$(jq -ces '
        select(length == 1) | .[0] | objects
        | .results |= (arrays // [] | map(objects) | .[:4])
        | .failure |= (objects // null)
    ' 2>/dev/null < "$RUNTIME/comparison.json"); then
        printf '%s\n' "$cache"
    else
        printf '{}\n'
    fi
}

comparison_view() {
    local operation=$1 repository=$2 status=$3 now
    now=$(date +%s) || return
    {
        printf '%s\n' "$status"
        comparison_cache
    } | jq -cs --arg operation "$operation" --argjson repository "$repository" \
        --argjson now "$now" -f "$COMPARISON_FILTER"
}

fetch_comparison() (
    local pair=$1 api_path base target temporary metadata now code retry_after reset status=unavailable
    local -a headers
    api_path=$(jq -er '.apiPath' <<< "$pair") || return
    base=$(jq -er '.base' <<< "$pair") || return
    target=$(jq -er '.target' <<< "$pair") || return
    temporary=$(mktemp -d -- "$RUNTIME/.compare.XXXXXXXX") || return
    trap 'rm -rf -- "$temporary"' EXIT

    # Keep every page tied to the same immutable pair. Reset HTTP metadata so
    # a failed later page cannot inherit a previous response's status/headers.
    fetch_page() {
        local page=$1
        code=000
        headers=()
        if metadata=$(curl --disable --silent --proto '=https' --connect-timeout 3 --max-time 6 \
            --max-filesize 2097152 --cacert /etc/ssl/certs/ca-bundle.crt \
            --header 'Accept: application/vnd.github+json' \
            --output "$temporary/response" \
            --write-out '%{http_code}\n%header{retry-after}\n%header{x-ratelimit-reset}' \
            -- "https://api.github.com/repos/$api_path/compare/$base...$target?per_page=20&page=$page"); then
            mapfile -t headers <<< "$metadata"
            code=${headers[0]:-000}
        fi
        [[ $code == 200 ]] || return 1
        now=$(date +%s) || return
        jq -ces --arg operation response --argjson pair "$pair" --argjson now "$now" \
            --argjson page "$page" -f "$COMPARISON_FILTER" \
            < "$temporary/response" > "$temporary/page-$page.json" 2>/dev/null
    }

    local entry
    collect_preview() {
        local ahead start_page end_page page
        local -a pages=()
        fetch_page 1 || return
        ahead=$(jq -er '.incoming' "$temporary/page-1.json") || return
        # The API is oldest-first. The latest 20 span at most two final pages.
        start_page=$((ahead > 20 ? (ahead - 20) / 20 + 1 : 1))
        end_page=$((ahead > 0 ? (ahead + 19) / 20 : 1))
        for ((page = start_page; page <= end_page; page++)); do
            if ((page != 1)); then
                fetch_page "$page" || return
            fi
            pages+=("$temporary/page-$page.json")
        done

        entry=$(jq -ces --slurpfile first "$temporary/page-1.json" '
            $first[0] as $initial
            | select(all(.[]; .repository == $initial.repository and .base == $initial.base
                  and .target == $initial.target and .incoming == $initial.incoming
                  and .outgoing == $initial.outgoing and .relationship == $initial.relationship))
            | [.[].commits[]] as $commits
            | select(($commits | unique_by(.sha) | length) == ($commits | length))
            | $commits[-20:] as $tail
            | select(($tail | length) == ([20, $initial.incoming] | min)
                  and ($initial.incoming == 0 or any($tail[]; .sha == $initial.target)))
            | $initial + {checkedAt: .[-1].checkedAt, previewOrder: "latest", commits: $tail}
        ' "${pages[@]}") || return
    }

    if collect_preview; then
        comparison_cache | jq -c --argjson result "$entry" '
            del(.failure) | .results = ([$result] + ((.results // []) | map(select(
                .repository != $result.repository or .base != $result.base or .target != $result.target
            ))))[:4]
        '
        return
    fi

    now=$(date +%s) || return
    local retry_at=$((now + 900))
    if [[ $code == 403 || $code == 429 ]]; then
        status=rate-limited
        retry_after=${headers[1]:-}
        reset=${headers[2]:-}
        if [[ $retry_after =~ ^[0-9]{1,10}$ ]]; then
            retry_at=$(( now + 10#$retry_after > retry_at ? now + 10#$retry_after : retry_at ))
        fi
        if [[ $reset =~ ^[0-9]{1,10}$ ]]; then
            retry_at=$(( 10#$reset > retry_at ? 10#$reset : retry_at ))
        fi
        retry_at=$(( retry_at > now + 86400 ? now + 86400 : retry_at ))
    fi
    comparison_cache | jq -c --argjson pair "$pair" --arg status "$status" \
        --argjson checkedAt "$now" --argjson retryAt "$retry_at" \
        '.failure = ($pair | del(.apiPath) | . + {$status, $checkedAt, $retryAt})'
)

publish_comparison() (
    local repository=$1 lock status
    exec {lock}>> "$RUNTIME/lock" || return
    flock "$lock" || return
    status=$(jq -c --argjson repository "$repository" \
        'select(.comparison.repository == $repository)' "$RUNTIME/status.json") || return
    [[ -n $status ]] || return 0
    status=$(comparison_view present "$repository" "$status") || return
    publish_observation "$RUNTIME/status.json" 644 "$status"
)

observe_local() (
    local filter=$1 repository=$2 cache=$RUNTIME/remote.json
    local lock remote deployment result attempt current profile boot_id running changed_at now status enriched
    local current_mtime profile_mtime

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
        jq -cn --arg host "$HOST_NAME" --argjson repository "$repository" --argjson remote "$remote" \
            --argjson deployment "$deployment" --argjson result "$result" --argjson attempt "$attempt" \
            --arg current "$current" --arg profile "$profile" --arg boot_id "$boot_id" \
            --argjson running "$running" --argjson changed_at "$changed_at" --argjson now "$now" \
            '$ARGS.named | if .current == "" then .current = null else . end
                         | if .profile == "" then .profile = null else . end' |
            jq -c --arg operation status -f "$filter"
    ) || return
    if enriched=$(comparison_view present "$repository" "$status"); then
        status=$enriched
    fi
    publish_observation "$RUNTIME/status.json" 644 "$status"
)

observe() (
    local filter=$1 mode=$2 repository=$3 cache=$RUNTIME/remote.json
    if [[ $mode != poll ]]; then
        observe_local "$filter" "$repository"
        return
    fi

    local poll_lock remote status pair comparison
    exec {poll_lock}>> "$RUNTIME/poll.lock" || return
    flock -n "$poll_lock" || return 0
    remote=$(read_observation "$cache") || return
    remote=$(poll_main "$filter" "$repository" "$remote") || return
    publish_observation "$cache" 600 "$remote" || return
    observe_local "$filter" "$repository" || return

    # The latest public snapshot chooses the pair. Do not retain the observation
    # lock during HTTP; after fetching, enrich only the latest local snapshot.
    status=$(cat "$RUNTIME/status.json") || return 0
    pair=$(comparison_view request "$repository" "$status") || return 0
    [[ -n $pair ]] || return 0
    comparison=$(fetch_comparison "$pair") || return 0
    publish_observation "$RUNTIME/comparison.json" 600 "$comparison" || return 0
    publish_comparison "$repository" || return 0
)

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    umask 077
    JSON_READER=$1
    COMPARISON_FILTER=$3
    HOST_NAME=$6
    observe "$2" "$4" "$5"
fi
