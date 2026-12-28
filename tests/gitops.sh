#!/usr/bin/env bash
# shellcheck disable=SC2016
set -euo pipefail

# shellcheck source=/dev/null
source "$1"
# shellcheck disable=SC2034 # Read by the sourced implementation.
JSON_READER=$2

root=$(mktemp -d)
trap 'gpgconf --kill gpg-agent; rm -rf -- "$root"' EXIT
remote=$root/source
STATE=$root/state
ENROLLMENT=$root/inputs
CURRENT=$root/current
PROFILE=$root/profile
# shellcheck disable=SC2034 # Read by the sourced implementation.
BOOT_ID=$root/boot
old=$root/old
new=$root/new
export HOME=$root/home GNUPGHOME=$root/home/.gnupg
export GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
umask 077
mkdir -p "$remote" "$STATE" "$ENROLLMENT/hardware" "$GNUPGHOME" "$old/bin" "$new/bin"
ln -s "$old" "$CURRENT"
ln -s "$old" "$PROFILE"
printf 'initial\n' > "$BOOT_ID"

reject() {
    if "$@"; then
        printf 'Unexpected success: %s\n' "$1" >&2
        return 1
    fi
}

key() {
    gpg --batch --passphrase '' --quick-gen-key "$1" ed25519 sign 0
    gpg --with-colons --list-keys "$1" | awk -F: '$1 == "fpr" { print $10 }'
}

source_git() { git -C "$remote" "$@"; }

developer=$(key 'Fixture Developer <dev@example.invalid>')
approver=$(key 'Fixture Approver <review@example.invalid>')
direct=$(key 'Fixture Direct Approver <direct@example.invalid>')
url=https://github.com/fixture/fixture.git
source_git init -q -b main
source_git config --global "url.file://$remote.insteadOf" "$url"
source_git config user.name Fixture
source_git config user.email dev@example.invalid
printf '{}' > "$remote/flake.nix"
printf '{}' > "$remote/flake.lock"
source_git add flake.nix flake.lock
tree=$(source_git write-tree)
revision=$(source_git commit-tree "-S$developer" -m fixture "$tree")
other=$(source_git commit-tree "-S$developer" -m 'different candidate' "$tree")
source_git update-ref refs/heads/main "$revision"
source_git update-ref refs/heads/testing "$other"
policy=$(jq -cn --arg url "$url" --arg developer "$developer" --arg approver "$approver" --arg direct "$direct" '
    {repository:$url, testingRepository:$url, target:"fixture", trustedSigners:[$developer],
     approvers:[$approver,$direct], directApprovers:[$direct], hardwareFiles:["fixture.nix"],
     activation:"switch", requireConfirmation:false, confirmSeconds:30, enable:true, healthUnits:["test.service"]}
')

try_checkout() (
    local directory
    directory=$(mktemp -d -- "$root/checkout.XXXXXXXX") || return
    trap 'rm -rf -- "$directory"' EXIT
    checkout "$directory" "${1:-$policy}" "${3:-main}" "${2:-$revision}"
)

reject try_checkout "$(jq -c '.repository = "file:///fixture"' <<< "$policy")"
reject try_checkout "$policy" '0000000000000000000000000000000000000000'
reject try_checkout
ring=$ENROLLMENT/trusted.asc
printf 'invalid\n' > "$ring"
reject try_checkout
gpg --armor --export "$developer" "$approver" "$direct" > "$ring"
reject try_checkout
reject try_checkout "$policy" "$other" testing
hardware=$ENROLLMENT/hardware/fixture.nix
printf '{}' > "$hardware"
try_checkout "$policy" "$other" testing | jq -e --arg revision "$other" '.revision == $revision'
reject try_checkout "$policy" latest testing
reject try_checkout "$policy" "$other"
reject try_checkout "$(jq -c '.testingRepository = null' <<< "$policy")" "$other" testing
tag=promote-$revision
source_git tag -u "$developer" -m 'not approved' "$tag" "$revision"
reject try_checkout
reject try_checkout "$(jq -c --arg developer "$developer" '.approvers = [$developer]' <<< "$policy")"
source_git tag -f -u "$approver" -m approved "$tag" "$revision"
identity=$(try_checkout)
jq -e --arg revision "$revision" \
    '.revision == $revision and .hardware == "79c40947b1cf742927dd40f09b69925acaa86ffb863746642f4e59dda9447cb8"' \
    <<< "$identity"
[[ $(try_checkout "$policy" latest) == "$identity" ]]
reject try_checkout "$(jq -c '.trustedSigners = []' <<< "$policy")"
source_git tag -f -u "$approver" -m 'different object' "$tag" "$other"
reject try_checkout
source_git tag -f -u "$approver" -m approved "$tag" "$revision"
for signer in "$approver" "$direct"; do
    tip=$(source_git commit-tree "-S$signer" -m 'direct update' "$tree")
    source_git update-ref refs/heads/main "$tip"
    if [[ $signer == "$direct" ]]; then
        try_checkout "$policy" latest | jq -e --arg tip "$tip" '.revision == $tip'
    else
        reject try_checkout "$policy" latest
    fi
done
source_git update-ref refs/heads/main "$revision"
printf '{ changed = true; }' > "$hardware"
[[ $(try_checkout | jq -r '.hardware') != "$(jq -r '.hardware' <<< "$identity")" ]]
mv "$hardware" "$hardware.real"
ln -s "$hardware.real" "$hardware"
reject try_checkout
rm "$hardware"
mv "$hardware.real" "$hardware"

# Real Git and locking, with fake Nix and systemd for host safety.
export FIXTURE=$root
calls=$root/calls
touch "$calls"
printf '#!%s\n' "$BASH" > "$old/bin/switch-to-configuration"
cat >> "$old/bin/switch-to-configuration" <<'SH'
set -eu
system=${0%/bin/*}
for fd in /proc/$$/fd/*; do
    if [[ $(readlink "$fd" || true) == "$FIXTURE/state/lock" ]]; then
        printf 'Activation inherited the deployment lock\n' >&2
        exit 1
    fi
done
printf 'activate %s %s\n' "$system" "$1" >> "$FIXTURE/calls"
if [[ $1 == boot && ${FAILURE:-} == activate && $system != "$FIXTURE/old" ]]; then
    exit 1
fi
if [[ $1 == test || $1 == switch ]]; then
    ln -sfn "$system" "$FIXTURE/current"
fi
SH
cp "$old/bin/switch-to-configuration" "$new/bin/switch-to-configuration"
chmod +x "$old/bin/switch-to-configuration" "$new/bin/switch-to-configuration"

nix() {
    printf 'nix %s\n' "$*" >> "$calls"
    [[ $2 == --no-update-lock-file && $3 == --no-write-lock-file ]] || return 1
    [[ $1 != "${FAILURE:-}" ]] || return 1
    case "$1" in
        eval) printf 'fixture' ;;
        build) ln -sfn "$new" "$STATE/candidate" ;;
    esac
}
nix-env() {
    printf 'nix-env %s\n' "$*" >> "$calls"
    [[ $1 == --profile && $3 == --set ]] || return 1
    ln -sfn "$4" "$2"
}
systemctl() { printf 'systemctl %s\n' "$*" >> "$calls"; }
systemd-run() { printf 'systemd-run %s\n' "$*" >> "$calls"; }
fixture_ssh_clock() {
    case "$1" in
        boottime) printf '%s\n' "$fixture_now" ;;
        fresh)
            [[ $fixture_fresh == true && $3 == "$fixture_ready" ]] &&
                jq -en --argjson now "$fixture_now" --argjson deadline "$2" '$now < $deadline' > /dev/null
            ;;
    esac
}
# shellcheck disable=SC2034 # Read by the sourced implementation.
SSH_CLOCK=fixture_ssh_clock
fixture_now=1500.25
fixture_ready=$fixture_now
fixture_fresh=false
export FAILURE=

# The production dispatcher refuses contention before touching state.
# shellcheck disable=SC2094 # Both processes must open the same lock file.
(
    flock -x 9
    reject with_deployment_lock "$policy" gitops apply main latest
    [[ ! -s $calls && ! -e $STATE/deployment.json ]]
) 9>> "$STATE/lock"
args=("$policy" gitops apply main latest)
source_git update-ref -d refs/heads/main
reject with_deployment_lock "${args[@]}"
source_git update-ref refs/heads/main "$revision"
source_git tag -d "$tag"
reject with_deployment_lock "${args[@]}"
[[ ! -s $calls && $CURRENT -ef $old && $PROFILE -ef $old ]]
jq -e --arg revision "$revision" '.status == "failed" and .revision == $revision' "$STATE/result.json"
source_git tag -u "$approver" -m approved "$tag" "$revision"
for FAILURE in eval build; do
    reject with_deployment_lock "${args[@]}"
    [[ $(tail -n1 "$calls") == "nix $FAILURE "* && ! -e $STATE/deployment.json ]]
    [[ $(sort -u "$calls" | cut -d' ' -f1 | sort -u) == nix ]]
done

boot_policy=$(jq -c '.activation = "boot"' <<< "$policy")
args=("$boot_policy" gitops apply main latest)
FAILURE=activate
reject with_deployment_lock "${args[@]}"
[[ $CURRENT -ef $old && $PROFILE -ef $old ]]
FAILURE=
with_deployment_lock "${args[@]}"
[[ $(tail -n1 "$calls") == "activate $new boot" && $root/gitops-previous -ef $old && $CURRENT -ef $old ]]
with_deployment_lock "$boot_policy" gitops restore
[[ $(tail -n1 "$calls") == "activate $old boot" ]]
with_deployment_lock "${args[@]}"
: > "$calls"
with_deployment_lock "${args[@]}"
[[ ! -s $calls ]]
ln -sfn "$new" "$CURRENT"
printf 'next-boot\n' > "$BOOT_ID"
with_deployment_lock "$boot_policy" gitops verify-boot
[[ $(tail -n1 "$calls") == 'systemctl is-active --quiet test.service' ]]
: > "$calls"
with_deployment_lock "${args[@]}"
[[ ! -s $calls ]]
jq -e '.status == "unchanged"' "$STATE/result.json"
with_deployment_lock "$boot_policy" gitops restore
[[ $(tail -n1 "$calls") == "activate $old switch" ]]

confirm_policy=$(jq -c '.requireConfirmation = true' <<< "$policy")
args=("$confirm_policy" gitops apply testing "$other")
with_deployment_lock "${args[@]}"
jq -e '.branch == "testing" and .status == "confirming" and .ready == 1500.25 and .deadline == 1530.25' \
    "$STATE/deployment.json"
[[ $CURRENT -ef $new && $PROFILE -ef $old ]]
token=$(jq -er '.token' "$STATE/deployment.json")
reject with_deployment_lock "$confirm_policy" gitops confirm "$other"
fixture_fresh=true
fixture_now=1530.25
reject with_deployment_lock "$confirm_policy" gitops confirm "$other"
with_deployment_lock "$confirm_policy" gitops expire 'different-token'
[[ $CURRENT -ef $new ]]
with_deployment_lock "$confirm_policy" gitops expire "$token"
[[ $(tail -n1 "$calls") == "activate $old test" && $CURRENT -ef $old ]]
fixture_now=$fixture_ready
with_deployment_lock "${args[@]}"
printf 'wrong-boot\n' > "$BOOT_ID"
reject with_deployment_lock "$confirm_policy" gitops confirm "$other"
with_deployment_lock "$confirm_policy" gitops verify-boot
[[ $CURRENT -ef $old ]]
with_deployment_lock "${args[@]}"
with_deployment_lock "$confirm_policy" gitops confirm "$other"
jq -e '.status == "switch" and .token == null' "$STATE/deployment.json"
[[ $PROFILE -ef $new && $CURRENT -ef $new ]]

jq -c '.status = "activating"' "$STATE/deployment.json" > "$root/interrupted"
mv "$root/interrupted" "$STATE/deployment.json"
reject with_deployment_lock "$policy" gitops apply main latest
with_deployment_lock "$policy" gitops restore
[[ $PROFILE -ef $old && $CURRENT -ef $old ]]
printf 'broken\n' > "$STATE/deployment.json"
reject with_deployment_lock "$policy" gitops apply main latest
printf '{"unused":01}\n' > "$STATE/deployment.json"
reject with_deployment_lock "$policy" gitops apply main latest
