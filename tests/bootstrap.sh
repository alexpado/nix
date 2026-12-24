#!/usr/bin/env bash
set -euo pipefail

# Exercise the real Git index and Nix parser in a disposable installer checkout.
script=$(readlink -e "$1")
targets=$(readlink -e "$2")
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export work targets HOME="$work" NIX_REMOTE=dummy://
repo=$work/checkout
git init -q "$repo"
mkdir "$repo"/{scripts,hardware}
cp "$script" "$repo/scripts/bootstrap.sh"
touch "$repo/flake.lock" "$repo/unrelated"
cd "$work"
scan=hardware/freya-lab.nix
inputs=hardware/freya-lab-inputs.nix
nvme=/dev/disk/by-id/nvme-eui.test
export nvme
jq -e 'keys == ["freya-lab"] and .["freya-lab"].layout == "uefi-btrfs"' "$targets" >/dev/null

unexpected() {
    echo "$*" >> "$work/unexpected"
    exit 1
}
nix() {
    [[ $* == 'eval --no-update-lock-file --json .#lib.installTargets' ]] || unexpected nix "$@"
    cat "$targets"
}
sudo() {
    [[ $1 == nixos-generate-config ]] || unexpected sudo "$@"
    "$@"
}
uname() { echo "${arch:-x86_64}"; }
readlink() {
    case ${!#} in
        /sys/firmware/efi/efivars) [[ ! ${bios:-} ]] && echo "${!#}" ;;
        /dev/disk/by-id/nvme-*) echo "${resolved:-/dev/nvme0n1}" ;;
        /dev/disk/by-id/ata-test) echo /dev/sda ;;
        *) command readlink "$@" ;;
    esac
}
lsblk() {
    [[ $* == *--tree* ]] || unexpected lsblk "$@"
    cat "$work/disks"
}
udevadm() {
    case $* in
        *--query=path*) echo "${mock_sys:-/devices/pci0000:00/mock}" ;;
        *--query=symlink*--name=/dev/nvme0n1)
            echo "${mock_links-/dev/disk/by-id/nvme-alias $nvme /dev/disk/by-id/nvme-x-part1}" ;;
        *--query=symlink*--name=/dev/sda) echo /dev/disk/by-id/ata-test ;;
        *) unexpected udevadm "$@" ;;
    esac
}
nixos-generate-config() {
    [[ $* == '--show-hardware-config --no-filesystems' ]] || unexpected scan "$@"
    echo "{ lib, ... }: { nixpkgs.hostPlatform = lib.mkDefault \"x86_64-linux\"; ${extra:-} }"
    if [[ ${mounted:-} ]]; then
        jq '.blockdevices[0].mountpoints = ["/mnt"]' "$work/disks" > "$work/changed"
        mv "$work/changed" "$work/disks"
    fi
    [[ ! ${fail:-} ]]
}
export -f unexpected nix sudo uname readlink lsblk udevadm nixos-generate-config
for cmd in disko wipefs mkfs cryptsetup mount umount nixos-install nixos-enter nixos-rebuild \
           systemctl reboot shutdown poweroff; do
    printf '#!%s\nunexpected %s "$@"\n' "$BASH" "$cmd" > "$work/$cmd"
    chmod +x "$work/$cmd"
done
export PATH="$work:$PATH"

disk='{"type":"disk","tran":"nvme","path":"/dev/nvme0n1","model":"Test SSD",
       "maj:min":"259:0","size":500000000000,"ro":false,"rm":false,"mountpoints":[]}'
inventory() {
    jq "{blockdevices: [$1]}" <<< "$disk" > "$work/disks"
}
run() {
    local status=0
    bash "$repo/scripts/bootstrap.sh" <<< "$2" > output 2>&1 || status=$?
    if [[ $status != "$1" || -f unexpected || -n $(find "$repo/hardware" -name '.bootstrap.*') ]]; then
        cat output
        exit 1
    fi
}
reject() {
    run 1 "${2:-$yes}"
    grep -Fq "$1" output || { cat output; exit 1; }
    git -C "$repo" diff --cached --exit-code
}
yes=$'1\n1\ny'
inventory '.'
reject 'Invalid selection' 2
reject 'Invalid selection' $'1\n0'
reject 'Cancelled' $'1\n1\nn'
arch=aarch64 reject 'requires x86_64-linux'
bios=yes reject 'UEFI mode'
resolved=/dev/nvme0n1p1 reject 'Ambiguous disk identifier'
mock_links='' reject 'No eligible'
mock_links=/dev/disk/by-id/nvme-test-part1 reject 'No eligible'
mock_sys=/devices/virtual/block/mock reject 'No eligible'
for edit in 'type="part"' 'tran="usb"' 'ro=true' 'rm=true' 'model="QEMU NVMe"' \
            'mountpoints=["/iso"]' 'children=[{type:"part",mountpoints:["/mnt"]}]' \
            'children=[{type:"part",mountpoints:[],fstype:"iso9660"}]' \
            'children=[{type:"part",mountpoints:[],children:[{type:"crypt",mountpoints:["/"]}]}]'; do
    inventory ".$edit"
    reject 'No eligible'
done
inventory '.'
for definition in 'fileSystems."/" = {};' 'swapDevices = [];' 'boot.initrd.luks.devices.root = {};'; do
    extra=$definition reject 'storage definitions'
done
mounted=yes reject 'No eligible'
[[ ! -e $repo/$scan && ! -e $repo/$inputs ]]

inventory '., ., (.tran="sata" | .path="/dev/sda" | .model="Test SATA" | ."maj:min"="8:0")'
ln -s "$repo/unrelated" "$repo/$inputs"
reject 'Unsafe output path'
rm "$repo/$inputs"
touch "$repo/.git/index.lock"
reject 'index.lock'
rm "$repo/.git/index.lock"
[[ ! -e $repo/$scan && ! -e $repo/$inputs ]]
echo old-scan > "$repo/$scan"
echo old-inputs > "$repo/$inputs"
reject 'Kept existing files' "$yes"$'\ny\nn'
overwrite="$yes"$'\ny\ny'
fail=yes run 1 "$overwrite"
touch "$repo/.git/index.lock"
reject 'index.lock' "$overwrite"
rm "$repo/.git/index.lock"
[[ $(cat "$repo/$scan") == old-scan && $(cat "$repo/$inputs") == old-inputs ]]

run 0 "$overwrite"
grep -Fq '2) Test SATA' output
grep -Fq 'Test SSD - 500GB' output
grep -Fq -- '--dry-run' output
grep -Fq 'BEFORE REBOOT' output
[[ $(git -C "$repo" diff --cached --name-only) == "$inputs"$'\n'"$scan" ]]
nix-instantiate --eval --strict --json "$repo/$inputs" |
    jq -e --arg device "$nvme" --slurpfile targets "$targets" \
        '. == {device:$device, stateVersion:$targets[0]["freya-lab"].stateVersion, outputs:{}}'
run 0 $'1\n2\ny\ny\ny'
grep -Fq '/dev/disk/by-id/ata-test' "$repo/$inputs"
