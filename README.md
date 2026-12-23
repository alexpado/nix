# NixOS workstations and test server

Use the **reviewed Git checkout** and its `flake.lock`. Commands below run from the
repository root on x86_64 Linux with Nix's `nix-command` and `flakes` enabled.
The checkout can live anywhere; there is no copy step into `/etc/nixos`.

| Target | Purpose |
| --- | --- |
| `lab-laptop` | First install: UEFI, systemd-boot, Disko, Umbriel and Noctalia. Appears only after both laptop input files exist in the Git source. |
| `devexmachina` | Existing workstation, state version `25.05`. Uses its own scanned hardware and mounts. Never run Disko here. |
| `server-test` | Disposable headless QEMU guest with a console, admin account, key-only SSH and nginx. |

## Check and build without switching

```sh
git status --short --branch
nix fmt -- --fail-on-change
nix flake check --no-build
nix build --no-link .#checks.x86_64-linux.{bootstrap,desktop,separation,turbo}
nix build --no-link .#checks.x86_64-linux.{server-vm,workstation-vm} -L
nix build --no-link .#checks.x86_64-linux.laptop-fixture
nix build --no-link .#nixosConfigurations.devexmachina.config.system.build.toplevel
```

`nix flake check -L` runs all flake checks, including the full laptop fixture
and KVM tests. The bootstrap check runs ShellCheck and simulates device discovery,
confirmation, scan failures and rollback in a disposable Git repository.
The desktop check runs the pinned Umbriel and Noctalia validators,
lints the local plugin, and checks both sets of workspace shortcuts. The Turbo
test uses a temporary file and mocked Noctalia APIs. **The fixture is not an
installer**: it has a synthetic disk, test monitors and no signing identity.
It is a check, never a selectable host. The server test generates an ephemeral
SSH key inside the guest, exercises SSH and HTTP and reboots. The workstation
test checks the display manager, session discovery, authentication and isolation.

To try the separate interactive VM:

```sh
nix build .#nixosConfigurations.server-test.config.system.build.vm -o result-server
NIX_DISK_IMAGE="$(mktemp -d)/server.qcow2" ./result-server/bin/run-server-test-vm
```

This VM alone has console autologin and passwordless sudo for `admin`. Run
`curl localhost` there, then `sudo poweroff`. No SSH key is preinstalled. For
manual SSH, add your own **public** key to `~/.ssh/authorized_keys` in the
guest and arrange QEMU port forwarding. Never use this VM as a production host.

## First install: spare laptop only

### 1. Prepare the checkout on the installer

**Already installed?** Use [hardware file recovery](#recover-missing-laptop-hardware-files)
instead. For a fresh install, back up the laptop and test restoring the backup.
Unplug unrelated storage. Boot a recent minimal NixOS ISO in
UEFI mode with networking. Work in a root shell on the **installer**. Use
`sudo -i`, then:

```sh
export NIX_CONFIG='experimental-features = nix-command flakes'
nix shell nixpkgs#git nixpkgs#jq
git clone https://github.com/freya-shiyima/nix.git
cd nix
git log -1 --oneline
```

Confirm the reviewed revision and keep this shell open. The layout in
`disks/uefi-luks-btrfs.nix` creates GPT, a 1 GiB FAT32 ESP at `/boot`, and
LUKS2 (`cryptroot`) covering the remainder. Btrfs inside holds `@root`,
`@home` and `@nix` at `/`, `/home` and `/nix`. They share free space;
they are not independent backups. There is **no swap or hibernation** in this
layout. For memory pressure consider `zramSwap.enable = true;` in the host.
Hibernation needs persistent encrypted swap sized for the memory image and a
tested resume configuration. Zram cannot hold a hibernation image.

### 2. Prepare hardware files with bootstrap

```sh
./scripts/bootstrap.sh
```

Run as the checkout owner. Outside a root shell only the hardware scan uses
`sudo`. The script locates the checkout and lists hosts that opt in through
`installTargets` in their host module. Only `lab-laptop` qualifies, even before
its hardware files exist. Select it, then match the internal SATA or NVMe
**whole disk** by model, size and `/dev/disk/by-id/` identifier. Check the
serial against `lsblk` and the physical drive. Stop if anything is ambiguous.

Confirm the disk, then approve each existing file replacement separately.
Bootstrap scans hardware without filesystems, uses the locked nixpkgs release
for the initial `stateVersion`, and stages only `hardware/lab-laptop.nix` and
`hardware/lab-laptop-inputs.nix`. It prints the remaining commands for manual
review. It does not provision disks, install, activate, reboot, commit or push.
Continue at **Validate both files** below.

#### Manual fallback

For manual preparation, verify the platform and disk yourself. Exclude the ISO,
partitions, virtual devices and any disk in use, including mounted children.

```sh
test -d /sys/firmware/efi/efivars
uname -m
free -h
lspci -nnk
lsusb
cat /proc/bus/input/devices
lsblk -o NAME,PATH,SIZE,MODEL,SERIAL,TRAN,TYPE,MOUNTPOINTS
ls -l /dev/disk/by-id/
```

Stop unless the machine is x86_64 UEFI and the disk identity is certain.
Back up existing files before replacing them.

```sh
nixos-generate-config --show-hardware-config --no-filesystems > hardware/lab-laptop.nix
cat hardware/lab-laptop.nix
nix eval --raw --inputs-from . nixpkgs#lib.trivial.release
```

Keep the platform, firmware/CPU selection, drivers and initrd modules. Review
the scan for live-ISO artifacts. Remove any `fileSystems`, `swapDevices` and
`boot.initrd.luks.devices` definitions that would duplicate Disko.

Create `hardware/lab-laptop-inputs.nix`. Replace both placeholders. Use the
release of the NixOS system being installed (the pinned release above for
this flake), not the ISO's version. Keep it fixed after installation.

```nix
{
  device = "<verified whole-disk /dev/disk/by-id/ path>";
  stateVersion = "<initial release, YY.MM>";
  outputs = { };
  fido = false;
}
```

Stage the two reviewed files with `git add hardware/lab-laptop{,-inputs}.nix`.

#### Validate both files

Use the same files on the builder and installer. Review the scan for live-ISO
artifacts, confirm the disk and inspect the Disko dry-run before proceeding:

```sh
git diff --cached -- hardware/lab-laptop{,-inputs}.nix
nix flake check --no-build
nix eval --raw .#nixosConfigurations.lab-laptop.config.disko.devices.disk.system.device
nix eval --json .#nixosConfigurations.lab-laptop.config.fileSystems
nix eval --json .#nixosConfigurations.lab-laptop.config.boot.initrd.luks.devices
nix eval .#nixosConfigurations.lab-laptop.config.boot.loader.systemd-boot.enable
nix run .#disko -- --dry-run --mode destroy,format,mount --flake .#lab-laptop
```

Build the **real** configuration on a builder with enough free space before
erasing anything (the live ISO's RAM-backed store may be too small):

```sh
nix build --no-link .#nixosConfigurations.lab-laptop.config.system.build.toplevel
```

### 3. Provision once and install

On the installer, inspect the evaluated path again immediately before use:

```sh
disk=$(nix eval --raw .#nixosConfigurations.lab-laptop.config.disko.devices.disk.system.device)
printf 'Selected: %s\n' "$disk"
readlink -e "$disk"
lsblk -o NAME,PATH,SIZE,MODEL,SERIAL,TRAN,TYPE,MOUNTPOINTS "$disk"
test "$(lsblk -dnro TYPE "$disk")" = disk
```

**The next command erases the entire selected disk.** Stop on any failed
check, unexpected mount or mismatch with the physical serial/model/capacity.
Use a strong interactive LUKS passphrase and keep an offline recovery copy.

```sh
nix run .#disko -- --mode destroy,format,mount --flake .#lab-laptop
findmnt -R /mnt
lsblk -f "$disk"
```

Confirm `/mnt`, `/mnt/home` and `/mnt/nix` are the expected Btrfs subvolumes
on the unlocked device and `/mnt/boot` is the ESP. Only then install:

```sh
nixos-install --flake .#lab-laptop
nixos-enter --root /mnt -c 'passwd alexpado'
```

Set the root recovery password at the installer prompt. Keep passwords,
hashes, recovery material, GPG keys, token mappings and VPN credentials out of
the checkout, command arguments, logs and Nix store.

### 4. Before reboot: preserve the entire checkout

**Staging is not a backup.** The ISO's writable filesystem disappears at
shutdown. A fresh clone will lack the staged hardware files and the laptop
output will disappear. Verify `/mnt/home` is mounted on the installed disk.
From the installer checkout, copy into a **new** directory, including `.git`
(with its index), both hardware files and `flake.lock`. Stop on any error:

```sh
findmnt --mountpoint /mnt/home
mkdir /mnt/home/alexpado/nix && cp -a . /mnt/home/alexpado/nix/
nixos-enter --root /mnt -c 'chown -R alexpado:users /home/alexpado/nix'
for file in flake.lock hardware/lab-laptop{,-inputs}.nix; do
  cmp "$file" "/mnt/home/alexpado/nix/$file" || break
done
nixos-enter --root /mnt -c 'su - alexpado -c "cd ~/nix && git status --short && git ls-files --error-unmatch flake.lock hardware/lab-laptop.nix hardware/lab-laptop-inputs.nix"'
```

Confirm all three paths are listed and keep a separate private backup.
Shut down, remove the ISO and cold boot. Test passphrase unlock,
console login (Ctrl+Alt+F3), `sudo -v` and the Umbriel session **before**
adding token-based unlock.

### Recover missing laptop hardware files

On the **running installed laptop**, restore the original checkout and lock
from backup if possible. Otherwise clone the fork, check out the revision used
to install and work there as `alexpado`. Keep any surviving files. Do **not**
run bootstrap, Disko, formatting or installation commands for this repair.

```sh
findmnt --mountpoint /
sudo cryptsetup status cryptroot
lsblk -o NAME,PATH,SIZE,MODEL,SERIAL,TYPE,FSTYPE,MOUNTPOINTS
ls -l /dev/disk/by-id/
sudo nixos-generate-config --show-hardware-config --no-filesystems > hardware/lab-laptop.nix.new
cat hardware/lab-laptop.nix.new
```

Check the scan for the correct platform and drivers and no `fileSystems`,
`swapDevices` or `boot.initrd.luks.devices`. If the scan was lost, move the
reviewed file into place with `mv -i hardware/lab-laptop.nix{.new,}`.
Trace `cryptroot` back through its LUKS partition to the **parent disk**.
Verify the existing whole-disk by-id link with `readlink -e`. If needed,
recreate `hardware/lab-laptop-inputs.nix` using the manual template above,
that disk identity and the **original** `stateVersion` from installation
records or backup. The current OS or updated lock may report a different
release. Stop if uncertain. Restore any custom output mappings and FIDO setting.

```sh
git add -- hardware/lab-laptop{,-inputs}.nix
git diff --cached -- hardware/lab-laptop{,-inputs}.nix
nix flake check --no-build
nix eval --raw .#nixosConfigurations.lab-laptop.config.system.stateVersion
nix eval --raw .#nixosConfigurations.lab-laptop.config.disko.devices.disk.system.device
nix eval --json .#nixosConfigurations.lab-laptop.config.fileSystems
nix eval --json .#nixosConfigurations.lab-laptop.config.boot.initrd.luks.devices
nixos-rebuild build --flake .#lab-laptop
```

Compare the evaluated layout with the running mounts and encryption mapping.
Once verified, run `sudo nixos-rebuild boot --flake .#lab-laptop` and back
up the recovered checkout privately before rebooting.

## Authentication and recovery

- Noctalia Greeter uses `greetd`, whose PAM stack delegates to `login`.
  The pinned Noctalia locker also uses `login`. `login` and `sudo` accept a
  mapped U2F token as an alternative to the password. There is no `nouserok`.
  Run `enroll-auth-key` once as **alexpado**, without sudo. It refuses to
  overwrite any existing mapping. For another key, back up the mapping privately
  and follow `man pamu2fcfg` for an additional device. Keep a console open
  while testing both methods. On the lock screen, press Enter with the field
  empty to start PAM, then touch the mapped key. PAM still requires a valid
  credential. Removing a Yubico USB device requests a session
  lock. The `yubikey`, `lock-on-removal` and `fido-unlock` imports are independent.
- Optional laptop disk unlock: identify the actual **LUKS partition** using
  `lsblk -f` and `sudo cryptsetup status cryptroot`. Confirm its UUID with
  `sudo cryptsetup luksUUID /dev/disk/by-id/<verified-partition>` (substitute
  the path first). With a working passphrase and an offline backup, run
  `sudo systemd-cryptenroll --fido2-device=auto /dev/disk/by-uuid/<verified-LUKS-UUID>`.
  Retain the passphrase slot. Set `fido = true;` in the laptop inputs, rebuild
  for the next boot and test both unlock methods. Enrolling U2F for PAM does
  not enroll the LUKS device.
- For a broken desktop, use a TTY, `journalctl -b -u greetd` and
  `journalctl --user -b -u umbriel`. Boot a previous generation from the
  systemd-boot menu or run `sudo nixos-rebuild switch --rollback`.
  For an unbootable laptop, boot the ISO, verify the disk again, then use
  **mount only**: `nix run .#disko -- --mode mount --flake .#lab-laptop`.
  Check `findmnt -R /mnt`, then `nixos-enter --root /mnt` for repairs or
  reinstall the known-good flake on the mounted filesystems. Generation
  rollback cannot undo formatting, lost keys or changes to home data.

## Desktop and migration notes

Umbriel starts Noctalia once. Workstations use UPower for battery level
and charging status. Noctalia provides the bar, notifications,
wallpaper picker, launcher, lock and polkit prompts. GNOME Keyring provides
Secret Service. Use Seahorse to make **Login** the default collection. A
password login can unlock it via PAM; a token-only login may require manual
keyring unlock. Restore personal signing keys privately and verify `gpg -K`
before signing. Noctalia GUI overrides in `~/.local/state/noctalia/settings.toml`
take precedence; a user `~/.config/umbriel/config.toml` shadows system defaults.

| Super + | Action |
| --- | --- |
| K / E / R / L | Alacritty / Nemo / launcher / lock |
| C / V / J / arrows | Close / float / toggle split / focus |
| 1 / 2 / 3 / 0 | dashboard / discord / music / bitwarden (panel) |
| 5 / 9 | code / moonlight (main external) |
| 4 / 6 | console / browsing (secondary external) |
| 7 / 8 | Create on demand on the current output |

Add Shift to a digit to move the window. Launch Moonlight on workspace 9 to
use Modrinth on the Windows PC. This avoids a lengthy local Modrinth build.
Leave `outputs = { };` until you can run `umbriel outputs` at home with the
lid open. Set `outputs.panel`, `outputs.main` and `outputs.secondary` to the
reported identities in the laptop inputs (`desktop.outputs` on devexmachina).
Named workspaces fall back to a live display when unplugged and return to
their `home_output` on reconnect. No display picker or fixed modes are needed.

Import a private WireGuard profile from outside the checkout with
`sudo nmcli connection import type wireguard file /private/path/wg0.conf`.
Restrict the original file to its owner. Review allowed IPs, DNS, autoconnect
and secret storage in NetworkManager. Use Noctalia's Network tab to toggle
the saved connection. Both the network and VPN indicators are enabled.
NetworkManager is the only tunnel manager. For per-user secrets, check the
unlocked keyring after login; never paste profile contents into an issue.

The Intel widget reads `intel_pstate/no_turbo` every two seconds, including
after resume. `0` permits boosting and `1` disables it. It is hidden when
unsupported. Only `alexpado` can invoke the dedicated sudo rule for the two
exact writes. A failed write/readback disables the action until the state
changes or the widget reloads. No boot-time write is made.

The workstation retains the application collection, Firefox, Spicetify,
osu! via Flathub (installed at runtime), tablet/Vial support, Zsh, signing,
Android tools, Node, Yarn, IDEs, rootless Docker and libvirt. Alacritty
replaces Yakuake; Kate remains a standalone editor. Plasma, SDDM, the KDE
agent, legacy Waybar scripts, channel aliases and destructive copy script are
retired. The separate CodeFusion flake is independent.

**Before switching devexmachina:** compare `hardware/devexmachina.nix` with
the live scan and confirm the encrypted root, ESP, Intel driver, Nextcloud
UUID and the three trusted interfaces. Trusted interfaces bypass the firewall.
Only this machine imports the Docker privileged-port wrapper, loopback and
gateway overrides. Check `findmnt --mountpoint /home/alexpado/Nextcloud` and
disable any duplicate client autostart; the user unit checks the mount.
The live workstation's printing, Intel acceleration, Godot/.NET and `freya`
account are host-local. Keep existing account passwords via mutable users;
set them interactively if needed. Review any local `/srv/shared` permissions
and personal ffmpeg scripts separately. No global writable ACL or password
hash is copied from the live system.

## Routine rebuilds and updates

Run in the Git checkout on the intended machine. Keep hardware changes in
your own reviewed revision. Inspect local changes before pulling.

```sh
git status --short --branch
git pull --ff-only
host=$(hostname -s)
nixos-rebuild build --flake ".#$host"
sudo nixos-rebuild boot --flake ".#$host"
```

Reboot for the selected generation. For an immediate routine switch instead
of `boot`, use `sudo nixos-rebuild switch --flake ".#$host"`. Use `boot` for
the first desktop cutover. Never include a disk operation in a rebuild.

Update inputs separately: `nix flake update nixpkgs` for one input or
`nix flake update` for all. Review `git diff -- flake.lock`, run `nix fmt`,
`nix flake check -L` and build the actual host before accepting the lock.
To reproduce from a fresh clone use the same reviewed revision and hardware
files, then `nix flake check --no-update-lock-file --no-build` and
`nixos-rebuild build --flake ".#$(hostname -s)"`. Do not bump state versions
as part of an input update.

To add a host, put its plain scan in `hardware/` and an explicit disk function
in `disks/` only for new installations. Add `modules/hosts/<name>/host.nix`
declaring `flake.nixosConfigurations.<name>` with `inputs.nixpkgs.lib.nixosSystem`.
Import the scan, one profile, users and selected features. Set hostname,
initial state version, boot and local policy there. Only flake-parts modules
belong under the auto-imported `modules/` tree. Add the new files to Git,
extend isolation checks and build the new output before deployment.

## Physical acceptance checklist

- [ ] Cold boot, passphrase and optional FIDO2, console/password recovery,
      graphical login, sudo, polkit, key removal, lock and unlock.
- [ ] `umbriel config validate`, `noctalia config validate`, one shell,
      US International, French formats, split toggle, all digit and move keys.
- [ ] Battery and charging status, lid/suspend/resume, brightness, audio, touchpad, three displays,
      undock/redock, Moonlight on 9, OBS/browser sharing, X11 and clipboard.
- [ ] Turbo in both directions versus `cat /sys/devices/system/cpu/intel_pstate/no_turbo`,
      after power-profile changes and resume; hidden on unsupported hardware.
- [ ] WireGuard private DNS and routing connected, disconnected and after
      relogin. Check keyring, Nextcloud where applicable, Docker and libvirt.
- [ ] Rebuild from the same Git revision and lock, reboot, verify home data
      and recovery access before moving on to devexmachina.
