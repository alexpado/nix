#!/usr/bin/env bash
# shellcheck disable=SC2016
set -euo pipefail

# shellcheck source=/dev/null
source "$1"
filter=$2
# shellcheck disable=SC2034 # Read by the sourced implementation.
JSON_READER=$3
repository=https://github.com/fixture/nix.git
deployed=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
candidate=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
tip=cccccccccccccccccccccccccccccccccccccccc
now=200000
FIXTURE_NOW=$now
FIXTURE_REPOSITORY=$repository
cached=$(jq -cn --arg repository "$repository" --arg revision "$tip" --argjson now "$now" \
    '{$repository, $revision, checkedAt: $now, seenAt: $now, reachable: true}')
base=$(jq -cn --arg repository "$repository" --arg deployed "$deployed" --argjson remote "$cached" --argjson now "$now" '
    {$repository, $remote, $now, deployment:{status:"switch", revision:$deployed, candidate:"current", bootId:"before"},
     result:{}, attempt:{}, current:"current", profile:"current", boot_id:"initial", running:false, changed_at:($now-100)}
')
pending=$(jq -cn --arg revision "$candidate" \
    '{status:"boot", $revision, candidate:"new", previous:"current", bootId:"initial"}')
failed=$(jq -cn --arg revision "$tip" --argjson now "$now" \
    '{status:"failed", branch:"main", $revision, time:($now-50), token:"never publish"}')

check() {
    local mutation=$1 assertion=$2 actual
    actual=$(jq -c --arg deployed "$deployed" --arg candidate "$candidate" --arg tip "$tip" \
        --argjson pending "$pending" --argjson failed "$failed" "$mutation" <<< "$base" |
        jq -c --arg operation status -f "$filter")
    if ! jq -e --arg deployed "$deployed" --arg candidate "$candidate" --arg tip "$tip" \
        "$assertion" <<< "$actual" > /dev/null; then
        printf 'Status fixture failed: %s\n%s\n' "$mutation" "$actual" >&2
        return 1
    fi
}

check '.' '.updateAvailable == true and .deployedRevision == $deployed'
check '.remote.revision = $deployed' '.updateAvailable == false'
check '.running = true' '.running == true'
check '.deployment = {}' '.deployedRevision == null and .updateAvailable == null'
check '.current = "manual" | .profile = "manual"' '.deployedRevision == null and .updateAvailable == null'
check '.profile = "manual-boot"' '.deployedRevision == null and .updateAvailable == null'
check '.deployment = $pending | .profile = "new"' \
    '.rebootRequired == true and .pendingRevision == $candidate and .updateAvailable == true and .verifying == false'
check '.deployment = $pending | .profile = "new" | .remote.revision = $candidate' \
    '.rebootRequired == true and .updateAvailable == false'
check '.deployment = $pending | .current = "new" | .profile = "new" | .boot_id = "rebooted"' \
    '.verifying == true and .rebootRequired == false and .updateAvailable == true'
check '.deployment = $pending | .current = "new" | .profile = "manual" | .boot_id = "rebooted"' '.verifying == false'
check '.deployment = $pending | .current = "new" | .profile = "new" | .boot_id = "rebooted"
       | .result = {status:"boot-unhealthy", revision:$candidate, time:.now}' \
    '.failed == true and .verifying == false and .pendingRevision == null and .updateAvailable == true'
check '.deployment = $pending | .boot_id = "rebooted"
       | .result = {status:"boot-unhealthy", revision:$candidate, time:.now}' '.failed == false'
check '.deployment = ($pending | .status = "confirming") | .current = "new"' \
    '.confirming == true and .pendingRevision == $candidate'
check '.deployment = ($pending | .status = "confirming")' '.confirming == false'
check '.deployment = ($pending | .status = "activating")' '.failed == true'
check '.deployment = ($pending | .status = "activating") | .running = null' '.failed == false and .running == null'

attempt='.result = $failed | .attempt = ($failed | {branch, revision})'
check "$attempt" '.failed == true'
check "$attempt | .running = true" '.failed == false'
check "$attempt | .remote.revision = \$candidate" '.failed == false'
check "$attempt | .changed_at = .now" '.failed == false'
check "$attempt | .current = \"manual\" | .profile = \"manual\"" '.failed == false'
check "$attempt | .attempt.revision = \$deployed" '.failed == false'
check "$attempt | .result.time = (.now - 86401) | .changed_at = 0" '.failed == false'
check '.deployment = $pending | .profile = "new" | .remote.reachable = false' \
    '.remoteState == "offline" and .remoteRevision == $tip and .rebootRequired == true and .updateAvailable == null'
check '.remote.checkedAt -= 1801' '.remoteState == "stale" and .updateAvailable == null'
check '.remote.checkedAt -= 1800' '.remoteState == "fresh"'
check '.remote.checkedAt = true' '.remoteState == "unavailable" and .checkedAt == null'
check '.remote.checkedAt = (.now + 1)' '.remoteState == "unavailable"'
check '.repository = null' '.remoteState == "unavailable"'
check '.remote.repository = "https://github.com/fixture/other.git"' '.remoteRevision == null'
check '.result = ($failed | .revision = "not a revision")' '.resultRevision == null'
check '.remote.revision += "\n"' '.remoteRevision == null and .remoteState == "offline"'

fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
date() { printf '%s\n' "$FIXTURE_NOW"; }
timeout() {
    [[ $1 == --foreground && $2 == --signal=KILL && $3 == 15s ]] || return 1
    shift 3
    "$@"
}
git() {
    : > "$fixture/git-called"
    [[ "$*" == "-c http.followRedirects=false ls-remote --exit-code --refs $FIXTURE_REPOSITORY refs/heads/main" ]] || return 1
    case "$git_response" in
        success) printf '%s\trefs/heads/main\n' "$tip" ;;
        extra) printf '%s\trefs/heads/main\n%s\trefs/heads/testing\n' "$tip" "$candidate" ;;
        newline) printf '%s\trefs/heads/main\n\n' "$tip" ;;
        timeout) return 137 ;;
    esac
}

git_response=success
[[ $(poll_main "$filter" "\"$repository\"" '{}') == "$cached" ]]
for git_response in extra newline timeout; do
    remote=$(poll_main "$filter" "\"$repository\"" "$cached")
    jq -e --arg tip "$tip" --argjson now "$now" \
        '.reachable == false and .revision == $tip and .seenAt == $now and .checkedAt == $now' <<< "$remote"
done
rm "$fixture/git-called"
[[ $(poll_main "$filter" null "$cached") == '{}' && ! -e $fixture/git-called ]]

STATE=$fixture/state
RUNTIME=$fixture/runtime
BOOT_ID=$fixture/boot
# shellcheck disable=SC2034 # Read by the sourced implementation.
CURRENT=$fixture/current PROFILE=$fixture/profile
mkdir "$STATE" "$RUNTIME"
printf 'fixture\n' > "$BOOT_ID"
printf 'malformed' > "$STATE/result.json"
deployment_running() { printf 'false\n'; }
(
    # The observer takes only its own lock, even during a deployment.
    flock -n 9
    observe "$filter" local "\"$repository\""
) 9>> "$STATE/lock"
public=$RUNTIME/status.json
jq -e '.remoteState == "unavailable" and .failed == false and .running == false
       and (has("token") or has("candidate") or has("previous") or has("repository") or has("hardware") | not)' "$public"
[[ $(stat -c %a "$public") == 644 ]]
[[ $(ls -A "$RUNTIME") == $'lock\nstatus.json' && ! -e $fixture/git-called ]]

printf '{"checkedAt":2e5,"seenAt":200000.0,"time":200000,"note":"unchanged 20e2"}' > "$RUNTIME/remote.json"
read_observation "$RUNTIME/remote.json" | jq -e \
    '.checkedAt == null and .seenAt == null and .time == 200000 and .note == "unchanged 20e2"'
printf '{} {}' > "$STATE/result.json"
[[ $(read_observation "$STATE/result.json") == '{}' ]]
printf '{"checkedAt":0200000,"seenAt":200000}' > "$RUNTIME/remote.json"
[[ $(read_observation "$RUNTIME/remote.json") == '{}' ]]
