# Shell body for pkgs.writeShellApplication (enroll-mfa).
# Run as the workstation account, not with sudo.
# Enroll credentials only; never change PAM, activate a generation or overwrite
# an existing factor. Requires an interactive, private terminal.
set -euo pipefail

fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }

(( EUID != 0 )) || fail "Run as your desktop account, without sudo."
[[ -t 0 && -t 1 ]] || fail "Run in an interactive, private terminal."
[[ $# == 0 ]] || fail "This script takes no arguments."

account=$(id -un)
[[ "$account" =~ ^[a-zA-Z_][a-zA-Z0-9_-]*$ ]] || fail "Unsupported account name."
mapping="${XDG_CONFIG_HOME:-$HOME/.config}/Yubico/u2f_keys"
state=/var/lib/workstation-mfa
totp="$state/totp/$account"

# Keep the original PAM U2F enrollment, including its use by sudo.
if [[ ! -e "$mapping" && ! -L "$mapping" ]]; then
    printf 'No existing YubiKey mapping. Insert your key and follow the prompt.\n'
    enroll-auth-key
fi
[[ -f "$mapping" && -s "$mapping" && ! -L "$mapping" ]] ||
    fail "Missing, empty or non-regular U2F mapping: $mapping"
awk -F: -v user="$account" '$1 == user && NF > 1 {found=1} END {exit !found}' "$mapping" ||
    fail "The U2F mapping has no entry for $account."

sudo -v
if sudo test -L "$state" || sudo test -L "$state/totp"; then
    fail "Unexpected symlink in MFA state directory."
fi
sudo install -d -o root -g root -m 0755 "$state"
sudo install -d -o root -g root -m 0700 "$state/totp"

dest="$state/u2f_keys"
if sudo test -e "$dest" || sudo test -L "$dest"; then
    if ! sudo test -f "$dest" || sudo test -L "$dest"; then
        fail "Existing MFA mapping is not a regular file."
    fi
    sudo cmp -s -- "$mapping" "$dest" ||
        fail "An existing MFA mapping differs; review it manually. Nothing overwritten."
    [[ "$(sudo stat -c '%u:%g:%a' "$dest")" == 0:0:644 ]] ||
        fail "Existing MFA mapping must be root:root, mode 0644."
    printf 'Existing MFA YubiKey mapping is unchanged.\n'
else
    sudo install -o root -g root -m 0644 -- "$mapping" "$dest"
    printf 'Copied existing YubiKey mapping for MFA.\n'
fi

if sudo test -e "$totp" || sudo test -L "$totp"; then
    if ! sudo test -f "$totp" || ! sudo test -s "$totp" || sudo test -L "$totp"; then
        fail "Existing TOTP file is empty or not a regular file."
    fi
    [[ "$(sudo stat -c '%u:%g:%a' "$totp")" == 0:0:600 ]] ||
        fail "Existing TOTP file must be root:root, mode 0600."
    printf 'Existing TOTP enrollment is unchanged.\n'
else
    authenticator=$(command -v google-authenticator) ||
        fail "Google Authenticator is missing; use the Nix-packaged enroll-mfa command."
    [[ "$authenticator" == /* && -x "$authenticator" ]] ||
        fail "Authenticator tool not found."

    # Generate in a private root-owned directory, then publish without clobbering.
    tmp=$(sudo mktemp -d "$state/totp/.enroll.XXXXXXXX")
    cleanup() {
        sudo rm -f -- "$tmp/secret"
        sudo rmdir -- "$tmp"
    }
    trap cleanup EXIT
    printf 'Scan the QR code on your phone. Save the emergency codes privately.\n'
    sudo "$authenticator" --time-based --disallow-reuse \
        --rate-limit=3 --rate-time=30 --window-size=3 --emergency-codes=5 \
        --secret="$tmp/secret"
    if ! sudo test -f "$tmp/secret" || ! sudo test -s "$tmp/secret" || sudo test -L "$tmp/secret"; then
        fail "Enrollment did not produce a valid secret file."
    fi
    sudo chown root:root "$tmp/secret"
    sudo chmod 0600 "$tmp/secret"
    sudo ln -T -- "$tmp/secret" "$totp" ||
        fail "Could not install TOTP without overwriting an existing file."
    cleanup
    trap - EXIT
    printf 'TOTP enrollment installed.\n'
fi

printf '\nEnrollment files ready:\n'
sudo stat -c '%U:%G %a %n' "$dest" "$totp"
printf '\nNo authentication configuration has been changed.\n'
printf 'Enable MFA declaratively only after enrollment; test with a recovery shell open.\n'
