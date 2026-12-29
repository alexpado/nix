#!/usr/bin/env bash
# shellcheck disable=SC2016
set -euo pipefail

# shellcheck source=/dev/null
source "$1"
filter=$2
# shellcheck disable=SC2034 # Read by the sourced implementation.
JSON_READER=$3
# shellcheck disable=SC2034 # Read by the sourced implementation.
COMPARISON_FILTER=$4 HOST_NAME=fixture-host
repository=https://github.com/fixture/nix.git
deployed=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
candidate=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
tip=cccccccccccccccccccccccccccccccccccccccc
now=200000
FIXTURE_NOW=$now
FIXTURE_REPOSITORY=$repository
FIXTURE_TIP=$tip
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
        success) printf '%s\trefs/heads/main\n' "$FIXTURE_TIP" ;;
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

mkdir "$fixture/generation" "$fixture/next"
ln -s "$fixture/generation" "$CURRENT"
ln -s "$fixture/generation" "$PROFILE"
write_deployment() {
    jq -cn --arg revision "$1" --arg status "${2:-switch}" \
        --arg candidate "${3:-$fixture/generation}" --arg previous "$fixture/generation" \
        '{$status, $revision, $candidate, $previous, bootId:"fixture"}' > "$STATE/deployment.json"
}
write_deployment "$deployed"

API_BODY=$fixture/api.json
API_CODE=200
API_RETRY=
API_BASE=$deployed
API_PATH=fixture/nix
API_RACE=false
API_FAIL_PAGE=0
API_FAIL_CODE=429
API_MUTATE_PAGE=0
API_CALLS=$fixture/api-calls
touch "$API_CALLS"
curl() {
    printf 'request\n' >> "$API_CALLS"
    local response url page code
    [[ $1 == --disable && "$*" == *'--max-filesize 2097152'* && "$*" != *--location* ]] || return 1
    url=${*: -1}
    [[ $url == "https://api.github.com/repos/$API_PATH/compare/$API_BASE...$FIXTURE_TIP?per_page=20&page="* ]] ||
        return 1
    page=${url##*=}
    [[ $page =~ ^[1-9][0-9]*$ ]] || return 1
    while [[ $1 != --output ]]; do shift; done
    response=$2
    # HTTP never runs with the local observation lock held.
    flock -n "$RUNTIME/lock" true || return
    jq -e '.remoteState == "fresh" and .comparison.status == "pending"' "$RUNTIME/status.json" > /dev/null ||
        return 1
    if [[ $API_RACE == true ]]; then
        write_deployment "$candidate"
        observe "$filter" local "\"$FIXTURE_REPOSITORY\"" || return
    fi
    code=$API_CODE
    if [[ $page == "$API_FAIL_PAGE" ]]; then code=$API_FAIL_CODE; fi
    [[ $code != timeout ]] || return 28
    if ! jq --argjson page "$page" '.commits |= .[(($page - 1) * 20):($page * 20)]' \
        "$API_BODY" > "$response" 2>/dev/null; then
        cp "$API_BODY" "$response" || return
    fi
    if [[ $page == "$API_MUTATE_PAGE" ]]; then
        jq '.behind_by += 1 | .status = "diverged"' "$response" > "$response.mutated" || return
        mv "$response.mutated" "$response" || return
    fi
    printf '%s\n%s\n\n' "$code" "$API_RETRY"
}

make_response() {
    jq -cn --arg base "$API_BASE" --arg tip "$FIXTURE_TIP" --arg status "$1" \
        --argjson ahead "$2" --argjson behind "$3" '
      {base_commit:{sha:$base}, $status, ahead_by:$ahead, behind_by:$behind, total_commits:$ahead,
       commits:[range(0; $ahead) | {
         sha:(if . == $ahead - 1 then $tip else (("0" * 40) + tostring)[-40:] end),
         commit:{message:"<b>Literal</b>\n\nDescription\u001b text",
                 author:{name:"Fixture",date:"1970-01-03T00:00:00Z"},
                 committer:{date:"1970-01-03T00:00:01Z"}},
         files:["never publish"]
       }], files:["never publish"]}
    ' > "$API_BODY"
}

poll() { observe "$filter" poll "\"$FIXTURE_REPOSITORY\""; }
local_only() { observe "$filter" local "\"$FIXTURE_REPOSITORY\""; }
calls() { [[ $(wc -l < "$API_CALLS") == "$1" ]]; }

make_response ahead 1 0
git_response=success
poll
jq -e --arg base "$deployed" --arg tip "$tip" --arg repository "$repository" '
    .host == "fixture-host" and .updateAvailable == true and .comparisonRevision == $base
    and (.comparison | .status == "current" and .repository == $repository and .base == $base and .target == $tip
      and .relationship == "ahead" and .incoming == 1 and .outgoing == 0 and .truncated == false
      and (.commits == [{sha:$tip,subject:"<b>Literal</b>",body:"Description text",
                        bodyTruncated:false,author:"Fixture",timestamp:172801}])
      and (has("files") | not))
' "$public"
[[ $(stat -c %a "$RUNTIME/comparison.json") == 600 ]]
calls 1
poll
rm "$fixture/git-called"
local_only
[[ ! -e $fixture/git-called ]]
calls 1
(
    flock -n 9
    poll
) 9>> "$RUNTIME/poll.lock"
[[ ! -e $fixture/git-called ]]
calls 1

ln -sfn "$fixture/next" "$PROFILE"
write_deployment "$candidate" boot "$fixture/next"
local_only
jq -e --arg base "$candidate" '
    .pendingRevision == $base and .comparisonRevision == $base and .rebootRequired
    and (.comparison | .status == "pending" and .base == $base and .incoming == null)
' "$public"
calls 1
API_BASE=$candidate
make_response diverged 22 2
poll
jq -e '.comparison | .status == "current" and .relationship == "diverged" and .incoming == 22
       and .outgoing == 2 and .truncated and (.commits | length == 20)
        and .commits[0].sha == (("0" * 40) + "2")[-40:]
        and .commits[-1].sha == .target' "$public"
calls 3

ln -sfn "$fixture/generation" "$PROFILE"
write_deployment "$deployed"
local_only
jq -e --arg base "$deployed" '.comparison | .status == "current" and .base == $base and .incoming == 1' "$public"
calls 3
git_response=timeout
poll
jq -e '.remoteState == "offline" and .updateAvailable == null and (.comparison == null)' "$public"
calls 3
git_response=success
poll
calls 3
FIXTURE_NOW=$((now + 1801))
local_only
jq -e '.remoteState == "stale" and .comparison == null' "$public"
calls 3
FIXTURE_NOW=$now

FIXTURE_TIP=$deployed
poll
jq -e '.updateAvailable == false and (.comparison | .relationship == "identical" and .incoming == 0 and .outgoing == 0)' "$public"
calls 3
FIXTURE_TIP=$tip
write_deployment "$candidate" confirming
poll
jq -e '.confirming == true and .comparisonRevision == null and .comparison == null' "$public"
calls 3
write_deployment "$deployed"

# A repository change cannot reuse a comparison for the same two object IDs.
FIXTURE_REPOSITORY=https://github.com/fixture/other.git
API_PATH=fixture/other
API_BASE=$deployed
API_CODE=429
API_RETRY=3600
poll
jq -e '.remoteState == "fresh" and .updateAvailable == true and
       (.comparison | .status == "rate-limited" and .relationship == "unknown" and .incoming == null)' "$public"
calls 4
FIXTURE_NOW=$((now + 1800))
write_deployment "$candidate"
poll
jq -e '.comparison | .status == "rate-limited" and .checkedAt == null' "$public"
calls 4
FIXTURE_NOW=$((now + 3600))
API_BASE=$candidate
API_CODE=404
poll
jq -e '.remoteState == "fresh" and .updateAvailable == true and .comparison.status == "unavailable"' "$public"
calls 5
poll
calls 5

FIXTURE_NOW=$((now + 4500))
API_CODE=200
printf '{"commits": [' > "$API_BODY"
poll
jq -e '.remoteState == "fresh" and .comparison.status == "unavailable"' "$public"
calls 6
FIXTURE_NOW=$((now + 5400))
API_CODE=timeout
poll
jq -e '.remoteState == "fresh" and .comparison.status == "unavailable"' "$public"
calls 7

FIXTURE_NOW=$((now + 6300))
API_CODE=200
API_BASE=$deployed
API_RACE=true
write_deployment "$deployed"
make_response behind 0 2
poll
jq -e --arg candidate "$candidate" '.comparison | .base == $candidate and .status == "pending"' "$public"
calls 8
write_deployment "$deployed"
local_only
jq -e '.comparison | .status == "current" and .relationship == "behind" and .incoming == 0 and .outgoing == 2' "$public"
calls 8

# Valid JSON is insufficient if it describes the wrong pair or an incomplete page.
pair=$(jq -cn --arg base "$API_BASE" --arg target "$FIXTURE_TIP" --arg repository "$FIXTURE_REPOSITORY" \
    '{$base, $target, $repository}')
make_response ahead 1 0
for invalid in '.base_commit.sha = ("0" * 40)' '.commits = []'; do
    if jq "$invalid" "$API_BODY" | jq -es --arg operation response --argjson pair "$pair" \
        --argjson now "$FIXTURE_NOW" -f "$COMPARISON_FILTER" > /dev/null; then
        printf 'Accepted mismatched or incomplete comparison\n' >&2
        exit 1
    fi
done


# The latest preview must be correct at page boundaries and with partial pages.
API_RACE=false
jq '.comparison.status = "pending"' "$public" > "$fixture/pending"
mv "$fixture/pending" "$public"
pair=$(jq -c --arg apiPath "$API_PATH" '. + {$apiPath}' <<< "$pair")
for incoming in 0 1 19 20 21 22 39 40 41 60 61 99 100 101 251; do
    if ((incoming == 0)); then
        make_response behind 0 2
    else
        make_response ahead "$incoming" 0
    fi
    before=$(wc -l < "$API_CALLS")
    result=$(fetch_comparison "$pair")
    after=$(wc -l < "$API_CALLS")
    ((after - before <= 3))
    jq -e --argjson incoming "$incoming" --arg tip "$FIXTURE_TIP" '
        .results[0] | .status == "current" and .incoming == $incoming
        and .previewOrder == "latest"
        and (.commits | length) == ([20, $incoming] | min)
        and (if $incoming == 0 then .commits == [] else .commits[-1].sha == $tip end)
        and (if $incoming > 20 then
            .commits[0].sha == (("0" * 40) + (($incoming - 20) | tostring))[-40:]
            else true end)
    ' <<< "$result"
done


# Later-page errors must not publish incomplete or inconsistent previews.
make_response ahead 41 0
API_FAIL_PAGE=3
API_RETRY=3600
result=$(fetch_comparison "$pair")
jq -e '.failure.status == "rate-limited" and .failure.retryAt - .failure.checkedAt >= 3600' <<< "$result"
API_FAIL_PAGE=0
API_MUTATE_PAGE=3
result=$(fetch_comparison "$pair")
jq -e '.failure.status == "unavailable"' <<< "$result"
