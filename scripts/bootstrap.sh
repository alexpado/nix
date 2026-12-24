#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

die() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

confirm() {
    local answer
    read -r -p "$1 [y/N]: " answer && [[ $answer == [yY] || $answer == [yY][eE][sS] ]]
}

select_index() {
    local answer
    read -r -p "$1: " answer || die "Selection cancelled."
    [[ $answer =~ ^[1-9][0-9]{0,5}$ ]] || die "Invalid selection."
    (( answer <= $2 )) || die "Invalid selection."
    index=$((answer - 1))
}

# Prefer a namespace or world-wide identifier over a model/serial alias.
disk_id() {
    local path=$1 links link best='' preferred=''
    local -a aliases
    links=$(udevadm info --root --query=symlink --name="$path") || die "Cannot query $path."
    read -r -a aliases <<< "$links"
    for link in "${aliases[@]}"; do
        [[ $link =~ ^/dev/disk/by-id/(ata|nvme|wwn)-[a-zA-Z0-9._:+-]+$ ]] || continue
        [[ ! $link =~ -part[0-9]+$ ]] || continue
        [[ $(readlink -e -- "$link") == "$path" ]] || die "Ambiguous disk identifier: $link"
        if [[ $link == */wwn-* || $link == */nvme-eui.* || $link == */nvme-uuid.* ]]; then
            if [[ -z $preferred || $link < $preferred ]]; then preferred=$link; fi
        elif [[ -z $best || $link < $best ]]; then
            best=$link
        fi
    done
    printf '%s' "${preferred:-$best}"
}

discover_disks() {
    local rows path number size model sys id
    local -A seen=()
    disks=()
    labels=()
    numbers=()
    # Keep the tree: a mounted partition, active mapper or live ISO disqualifies its parent.
    rows=$(lsblk --json --tree --bytes --output NAME,PATH,MAJ:MIN,TYPE,TRAN,MODEL,SIZE,RO,RM,MOUNTPOINTS,FSTYPE |
        jq -r '
          .blockdevices[]
          | select(.type == "disk" and .ro == false and .rm == false and .size > 0)
          | select((.tran == "sata" and (.path | test("^/dev/sd[a-z]+$"))) or
                   (.tran == "nvme" and (.path | test("^/dev/nvme[0-9]+n[0-9]+$"))))
          | select(.model != null and (.model | test("\\S")) and
                   (.model | test("QEMU|VBOX|Virtual|VMware"; "i") | not))
          | select(all(recurse(.children[]?);
              (.type == "disk" or .type == "part") and
              (.mountpoints | type == "array" and all(. == null or . == "")) and
              (.fstype != "iso9660" and .fstype != "udf")))
          | [.path, .["maj:min"], .size, (.model | gsub("[[:cntrl:]]"; "?"))] | @tsv
        ') || die "Could not read the block device tree."

    while IFS=$'\t' read -r path number size model; do
        [[ -n $path ]] || continue
        [[ $number =~ ^[0-9]+:[0-9]+$ ]] || die "Missing device number for $path."
        sys=$(udevadm info --query=path --name="$path") || die "Cannot identify $path."
        [[ $sys == /devices/* && $sys != */virtual/* && $sys != */virtio[0-9]* ]] || continue
        id=$(disk_id "$path") || exit 1
        [[ -n $id ]] || continue
        if [[ -n ${seen[$number]:-} ]]; then
            [[ ${seen[$number]} == "$id" ]] || die "Conflicting identities for $path."
            continue
        fi
        seen[$number]=$id
        disks+=("$id")
        numbers+=("$number")
        size=$(numfmt --to=si --suffix=B "$size")
        labels+=("$model - $size")
    done <<< "$rows"
    ((${#disks[@]})) || die "No eligible unmounted physical SATA or NVMe disks."
}

for cmd in dirname git nix nix-instantiate jq uname lsblk udevadm numfmt readlink \
           nixos-generate-config mktemp mv ln rm cat stat; do
    command -v "$cmd" >/dev/null || die "Required command missing: $cmd"
done
scan=(nixos-generate-config --show-hardware-config --no-filesystems)
if ((EUID != 0)); then
    command -v sudo >/dev/null || die "Hardware discovery requires sudo."
    scan=(sudo "${scan[@]}")
fi

script=$(readlink -e -- "${BASH_SOURCE[0]}")
cd -- "$(dirname -- "$script")/.."
[[ -d .git && -f flake.lock && -d hardware && ! -L hardware ]] || die "Use a complete Git clone."
[[ -O .git && -O hardware ]] || die "Run as the checkout owner, without sudo."
targets=$(nix eval --no-update-lock-file --json .#lib.installTargets)
names=$(jq -er 'keys[]' <<< "$targets") || die "No installation targets."
mapfile -t machines <<< "$names"
printf 'Available installation targets:\n'
for i in "${!machines[@]}"; do
    printf '  %d) %s\n' "$((i + 1))" "${machines[i]}"
done
select_index "Select machine" "${#machines[@]}"
host=${machines[index]}
[[ $host =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "Invalid host name."
target=$(jq -e --arg host "$host" '.[$host]' <<< "$targets")
system=$(jq -er '.system' <<< "$target")
boot=$(jq -er '.boot' <<< "$target")
layout=$(jq -er '.layout' <<< "$target")
release=$(jq -er '.stateVersion' <<< "$target")
account=$(jq -er '.account' <<< "$target")
template=$(jq -er '.template' <<< "$target")
[[ $account =~ ^[a-z_][a-z0-9_-]*$ && $template == *'@device@'* ]] || die "Unsupported target inputs."

printf 'Checking system compatibility...\n'
[[ $(uname -m)-linux == "$system" ]] || die "This target requires $system."
[[ $boot == uefi && -n $(readlink -e /sys/firmware/efi/efivars) ]] || die "Boot the ISO in UEFI mode."

printf 'Discovering hardware...\n'
discover_disks
printf 'Available disks:\n'
for i in "${!disks[@]}"; do
    printf '  %d) %s\n     %s\n' "$((i + 1))" "${labels[i]}" "${disks[i]}"
done
select_index "Select target disk" "${#disks[@]}"
device=${disks[index]}
number=${numbers[index]}
label=${labels[index]}
printf '\nTarget: %s\nState version: %s\nDisk: %s (%s)\nDisk layout: %s\n' \
    "$host" "$release" "$device" "$label" "$layout"
confirm "Generate configuration for this disk?" || die "Cancelled."

files=("$host.nix" "$host-inputs.nix")
paths=("hardware/${files[0]}" "hardware/${files[1]}")
declare -A originals=()
for path in "${paths[@]}"; do
    [[ ! -L $path && ( ! -e $path || -f $path ) ]] || die "Unsafe output path: $path"
    if [[ -e $path ]]; then
        originals[$path]=$(stat -c '%d:%i:%z' -- "$path")
        confirm "Replace $path and stage the replacement?" || die "Kept existing files."
    fi
done

tmp=$(mktemp -d hardware/.bootstrap.XXXXXXXX)
complete=false
cleanup() {
    local file
    if ! $complete; then
        for file in "${files[@]}"; do
            if [[ hardware/$file -ef $tmp/$file ]]; then rm -- "hardware/$file"; fi
            if [[ -e $tmp/old-$file ]]; then mv -T -- "$tmp/old-$file" "hardware/$file"; fi
        done
    fi
    rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

"${scan[@]}" > "$tmp/${files[0]}"
parsed=$(nix-instantiate --parse "$tmp/${files[0]}")
[[ $parsed == *hostPlatform* && $parsed == *"\"$system\""* ]] || die "Unexpected hardware scan."
[[ ! $parsed =~ (fileSystems|swapDevices|luks|disko)[[:space:]]*= ]] || die "Scan contains storage definitions."
printf '%s\n' "${template//@device@/$device}" > "$tmp/${files[1]}"
nix-instantiate --parse "$tmp/${files[1]}" >/dev/null

discover_disks
[[ ${disks[index]:-} == "$device" && ${numbers[index]:-} == "$number" && ${labels[index]:-} == "$label" ]] ||
    die "Disk selection changed during discovery. Start again."

# Keep both originals until the single Git index update succeeds.
for file in "${files[@]}"; do
    path=hardware/$file
    if [[ -n ${originals[$path]:-} ]]; then
        [[ $(stat -c '%d:%i:%z' -- "$path") == "${originals[$path]}" ]] || die "$path changed."
        mv -T -- "$path" "$tmp/old-$file"
    fi
    ln -T -- "$tmp/$file" "$path"
done
git add -- "${paths[@]}" || die "Could not stage hardware files. Restoring originals."
complete=true
printf '[OK] Staged %s\n' "${paths[@]}"
cat <<EOF

Preparation complete. No disks have been modified.
Review the staged files and validate from the repository root:
  git diff --cached -- ${paths[*]}
  nix flake check --no-build
  nix eval --json .#nixosConfigurations.$host.config.fileSystems
  nix eval --json .#nixosConfigurations.$host.config.disko.devices.disk.system.content.partitions.system.content.type
  nix eval --raw .#nixosConfigurations.$host.config.disko.devices.disk.system.device
  nix run .#disko -- --dry-run --mode destroy,format,mount --flake .#$host
  lsblk -o NAME,MODEL,SERIAL,SIZE,TYPE,MOUNTPOINTS $device

FIRST INSTALL ONLY. Verify the disk again. The next command ERASES it.
Run manually as root on the installer, then verify the mounts before installing:
  nix run .#disko -- --mode destroy,format,mount --flake .#$host
  findmnt -R /mnt
  nixos-install --flake .#$host
  nixos-enter --root /mnt -c 'passwd $account'

BEFORE REBOOT: preserve the entire checkout, including .git and flake.lock:
  findmnt --mountpoint /mnt/home
  mkdir /mnt/home/$account/nix && cp -a . /mnt/home/$account/nix/
  nixos-enter --root /mnt -c 'chown -R $account:users /home/$account/nix'
  for file in flake.lock ${paths[*]}; do cmp "\$file" "/mnt/home/$account/nix/\$file" || break; done
  nixos-enter --root /mnt -c 'su - $account -c "cd ~/nix && git status --short && git ls-files --error-unmatch flake.lock ${paths[*]}"'
EOF
