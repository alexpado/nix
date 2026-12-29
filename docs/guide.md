# NixOS workstations and test server

Use the **reviewed Git checkout** and its `flake.lock`. Commands below run from the
repository root on x86_64 Linux with Nix's `nix-command` and `flakes` enabled.
The checkout can live anywhere; there is no copy step into `/etc/nixos`.

| Target | Purpose |
| --- | --- |
| `freya-lab` | Physical integration lab. UEFI, unencrypted Btrfs, Umbriel and Noctalia. The real output requires both local hardware files in Git's view of the checkout. |
| `devexmachina` | Existing workstation, state version `25.05`. Uses its own scanned hardware and mounts. Never run Disko here. |
| `server-test` | Disposable headless QEMU guest with a console, admin account, key-only SSH and nginx. |

## Check and build without switching

```sh
git status --short --branch
nix fmt -- --fail-on-change
nix flake check --no-build
nix build --no-link .#checks.x86_64-linux.{bootstrap,desktop,pihole-widget,program-capabilities,separation,turbo,gitops,gitops-status,maintenance}
nix build --no-link .#checks.x86_64-linux.{server-vm,workstation-vm,gitops-vm} -L
nix build --no-link .#checks.x86_64-linux.freya-lab-fixture
nix build --no-link .#nixosConfigurations.devexmachina.config.system.build.toplevel
```

`nix flake check -L` runs all flake checks, including the full lab fixture
and KVM tests. The bootstrap check runs ShellCheck and simulates device discovery,
confirmation, scan failures and rollback in a disposable Git repository.
The desktop check runs the pinned Umbriel and Noctalia validators,
lints the local plugin, and checks both sets of workspace shortcuts. The Turbo
test uses a temporary file and mocked Noctalia APIs. **The fixture is not an
installer**: it has a synthetic disk, test monitors and no signing identity.
It is a check, never a selectable host. The server test generates an ephemeral
SSH key inside the guest, exercises SSH and HTTP and reboots. The workstation
test checks the display manager, session discovery, authentication and isolation.

GitOps deployment and observation use Bash and jq. The GitOps checks run
ShellCheck and use disposable repositories, signing keys, and state fixtures.
The desktop checks use a TOML parser (`yq`) to feed jq assertions.

The remaining repository Python is deliberate:

- `scripts/gitops-ssh.py` reads Linux `CLOCK_BOOTTIME` at full precision and
  compares it with the start time of a root-owned SSH server ancestor. This
  keeps pending confirmation deadlines compatible across updates and avoids
  relying on rounded uptime or the SSH client's environment.
- `tests/workstation-mfa.py` exercises the PAM conversation API directly
  through `ctypes`.
- The GitOps, server, and workstation VM `testScript` blocks use the NixOS test
  driver's Python API.

To try the separate interactive VM:

```sh
nix build .#nixosConfigurations.server-test.config.system.build.vm -o result-server
NIX_DISK_IMAGE="$(mktemp -d)/server.qcow2" ./result-server/bin/run-server-test-vm
```

This VM alone has console autologin and passwordless sudo for `admin`. Run
`curl localhost` there, then `sudo poweroff`. No SSH key is preinstalled. For
manual SSH, add your own **public** key to `~/.ssh/authorized_keys` in the
guest and arrange QEMU port forwarding. Never use this VM as a production host.

## Reinstall freya-lab

The lab cold boots to the greeter without a disk passphrase. **All lab data
is readable with physical disk access.** Use fresh, lab-only profiles. Keep
personal SSH and signing keys, browser sync, VPN profiles, production secrets
and personal data off the lab. The local `alexpado` desktop account needs a
distinct password. SSH and deployments are initially disabled.

### 1. Prepare the checkout on the installer

This replaces the previous encrypted installation, with no in-place conversion.
For missing files on an already installed **unencrypted** lab use
[hardware file recovery](#recover-missing-lab-hardware-files) instead.
Back up the laptop and test restoring the backup.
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
`disks/uefi-btrfs.nix` creates GPT, a 1 GiB FAT32 ESP at `/boot`, and
plain Btrfs on the remaining partition. The subvolumes are `@root`,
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
`installTargets` in their host module. Only `freya-lab` qualifies, even before
its hardware files exist. Select it, then match the internal SATA or NVMe
**whole disk** by model, size and `/dev/disk/by-id/` identifier. Check the
serial against `lsblk` and the physical drive. Stop if anything is ambiguous.

Confirm the disk, then approve each existing file replacement separately.
Bootstrap scans hardware without filesystems, uses the locked nixpkgs release
for the initial `stateVersion`, and stages only `hardware/freya-lab.nix` and
`hardware/freya-lab-inputs.nix`. It prints the remaining commands for manual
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
nixos-generate-config --show-hardware-config --no-filesystems > hardware/freya-lab.nix
cat hardware/freya-lab.nix
nix eval --raw --inputs-from . nixpkgs#lib.trivial.release
```

Keep the platform, firmware/CPU selection, drivers and initrd modules. Review
the scan for live-ISO artifacts. Remove any `fileSystems`, `swapDevices` and
`boot.initrd.luks.devices` definitions that would duplicate Disko.

Create `hardware/freya-lab-inputs.nix`. Replace both placeholders. Use the
release of the NixOS system being installed (the pinned release above for
this flake), not the ISO's version. Keep it fixed after installation.

```nix
{
  device = "<verified whole-disk /dev/disk/by-id/ path>";
  stateVersion = "<initial release, YY.MM>";
  outputs = { };
}
```

Stage the two reviewed files with `git add hardware/freya-lab{,-inputs}.nix`.
Keep them local; never include them in a public commit.

#### Validate both files

Use the same files on the builder and installer. Review the scan for live-ISO
artifacts, confirm the disk and inspect the Disko dry-run before proceeding:

```sh
git diff --cached -- hardware/freya-lab{,-inputs}.nix
nix flake check --no-update-lock-file --no-build
nix eval --raw .#nixosConfigurations.freya-lab.config.disko.devices.disk.system.device
nix eval --json .#nixosConfigurations.freya-lab.config.fileSystems
nix eval --json .#nixosConfigurations.freya-lab.config.boot.initrd.luks.devices | jq -e '. == {}'
nix eval .#nixosConfigurations.freya-lab.config.boot.loader.systemd-boot.enable
nix run .#disko -- --dry-run --mode destroy,format,mount --flake .#freya-lab
```

Build the **real** configuration on a builder with enough free space before
erasing anything (the live ISO's RAM-backed store may be too small):

```sh
nix build --no-link .#nixosConfigurations.freya-lab.config.system.build.toplevel
```

### 3. Provision once and install

On the installer, inspect the evaluated path again immediately before use:

```sh
disk=$(nix eval --raw .#nixosConfigurations.freya-lab.config.disko.devices.disk.system.device)
printf 'Selected: %s\n' "$disk"
readlink -e "$disk"
lsblk -o NAME,PATH,SIZE,MODEL,SERIAL,TRAN,TYPE,MOUNTPOINTS "$disk"
test "$(lsblk -dnro TYPE "$disk")" = disk
```

**The next command erases the entire selected disk.** Stop on any failed
check, unexpected mount or mismatch with the physical serial/model/capacity.
Only Akio should issue this command on the installer, after reviewing the dry-run.

```sh
nix run .#disko -- --mode destroy,format,mount --flake .#freya-lab
findmnt -R /mnt
lsblk -f "$disk"
```

Confirm `/mnt`, `/mnt/home` and `/mnt/nix` are the expected Btrfs subvolumes
on the second partition and `/mnt/boot` is the ESP. Only then install:

```sh
nixos-install --flake .#freya-lab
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
for file in flake.lock hardware/freya-lab{,-inputs}.nix; do
  cmp "$file" "/mnt/home/alexpado/nix/$file" || break
done
nixos-enter --root /mnt -c 'su - alexpado -c "cd ~/nix && git status --short && git ls-files --error-unmatch flake.lock hardware/freya-lab.nix hardware/freya-lab-inputs.nix"'
```

Confirm all three paths are listed and keep a separate private backup.
Shut down, remove the ISO and cold boot. Confirm the greeter appears without
intervention, test console login (Ctrl+Alt+F3), `sudo -v` and Umbriel, then
check `hostname`, `findmnt -t btrfs` and `git -C ~/nix status --short`.
Set up networking for the lab **before login**, using a dedicated management
link or lab-only network. Confirm it reconnects on a second cold boot.

### Recover missing lab hardware files

On the **running installed laptop**, restore the original checkout and lock
from backup if possible. Otherwise clone the fork, check out the revision used
to install and work there as `alexpado`. Keep any surviving files. Do **not**
run bootstrap, Disko, formatting or installation commands for this repair.

```sh
findmnt --mountpoint /
findmnt -t btrfs
lsblk -o NAME,PATH,SIZE,MODEL,SERIAL,TYPE,FSTYPE,MOUNTPOINTS
ls -l /dev/disk/by-id/
sudo nixos-generate-config --show-hardware-config --no-filesystems > hardware/freya-lab.nix.new
cat hardware/freya-lab.nix.new
```

Check the scan for the correct platform and drivers and no `fileSystems`,
`swapDevices` or `boot.initrd.luks.devices`. If the scan was lost, move the
reviewed file into place with `mv -i hardware/freya-lab.nix{.new,}`.
Trace the mounted Btrfs partition to its **parent disk**.
Verify the existing whole-disk by-id link with `readlink -e`. If needed,
recreate `hardware/freya-lab-inputs.nix` using the manual template above,
that disk identity and the **original** `stateVersion` from installation
records or backup. The current OS or updated lock may report a different
release. Stop if uncertain. Restore custom outputs and, if enrolled, compare
against the reviewed copies in `/etc/gitops/hardware` before enabling access.

```sh
git add -- hardware/freya-lab{,-inputs}.nix
git diff --cached -- hardware/freya-lab{,-inputs}.nix
nix flake check --no-build
nix eval --raw .#nixosConfigurations.freya-lab.config.system.stateVersion
nix eval --raw .#nixosConfigurations.freya-lab.config.disko.devices.disk.system.device
nix eval --json .#nixosConfigurations.freya-lab.config.fileSystems
nix eval --json .#nixosConfigurations.freya-lab.config.boot.initrd.luks.devices | jq -e '. == {}'
nixos-rebuild build --flake .#freya-lab
```

Compare the evaluated layout with the running mounts.
Once verified, run `sudo nixos-rebuild boot --flake .#freya-lab` and back
up the recovered checkout privately before rebooting.

## Enroll private lab access

These are separate, optional steps **after** the local installation. No
network, client key, deployment signer or release approval is pre-enrolled.
Keep the console available while testing. Reserve private IPv4 addresses for
both endpoints on the management network. Do not forward SSH from the WAN.

1. On the OpenCode machine, as `freya`, create a dedicated Ed25519 key if
   needed (`ssh-keygen -t ed25519 -f ~/.ssh/freya-lab`). Keep its private
   half there. Transfer just the `.pub` file over a trusted channel. Compare
   `ssh-keygen -lf` output on both machines.
2. On the lab as the local administrator, from `~/nix`, install the one
   approved public key (substitute the actual source path):

   ```sh
   sudo install -d -o root -g root -m 755 /etc/freya-lab
   sudo install -o root -g root -m 644 /path/to/freya-lab.pub /etc/freya-lab/authorized_keys
   ip -br -4 addr
   ```

3. Add this attribute **inside** the existing `hardware/freya-lab-inputs.nix`
   set. Replace all placeholders; the address must already be configured on
   that interface. `client` is the OpenCode machine's source address as seen
   by the lab. Only RFC 1918 addresses are accepted.

   ```nix
   access = {
     interface = "<management interface>";
     address = "<lab IPv4>";
     client = "<client IPv4>";
   };
   ```

   ```sh
   git add -- hardware/freya-lab-inputs.nix
   git diff --cached -- hardware/freya-lab-inputs.nix
   sudo nixos-rebuild switch --flake .#freya-lab
   systemctl is-active sshd
   sudo ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
   ```

   SSH binds only to the selected address, with the firewall port opened on
   that interface. Only `freya` from the selected client may use the root-owned
   key file. No password, root login, forwarding or user-managed authorized
   keys. An absent or invalid key file prevents SSH startup.
4. On the client, configure an SSH alias `freya-lab` with `HostName` set to
   the reserved address, `User freya`, `IdentityFile ~/.ssh/freya-lab` and
   `IdentitiesOnly yes`. Run `ssh -o StrictHostKeyChecking=ask freya-lab id`
   and compare the host fingerprint with the **console** before accepting.
   After a reinstall, verify the replacement before changing known hosts.
   Use `StrictHostKeyChecking=yes` thereafter. Reboot and check access from a
   fresh connection without a graphical login.

`freya` has a shell, build tools and journal access. Use an independent
checkout under `/home/freya` for development. Do not give the account
`wheel`, Nix trusted-user status or personal credentials. The local desktop
remains password protected. To revoke access, remove `access` and `deployment`
from the local inputs, rebuild at the console, terminate existing sessions
and remove the authorized key.

## GitOps enrollment and trust

**Activation of arbitrary NixOS code is root-equivalent.** Trusting a signer
for this lab grants deliberate administrative power. The three lab sudo
actions request a specific revision, confirm it or restore the saved generation.
They cannot supply a repository, host, command or system path. The signing and
access policies must be reviewed as carefully as the deployed code.

1. Obtain the permitted developer's **public OpenPGP certificate** and check
   its full primary fingerprint independently. On the signing machine export
   only public material with `gpg --armor --export "$fingerprint" > trusted.asc`.
   Transfer that file to the lab. For multiple identities include all required
   certificates in the export. Keep the public keyring current, including
   expiry and revocation updates.
2. Add the following next to `access` in the local lab inputs, substituting
   the verified uppercase 40-hex primary fingerprint:

   ```nix
   deployment = {
     enable = true;
     trustedSigners = [ "<developer fingerprint>" ];
   };
   ```

3. At the lab console review the **entire** scan, inputs and public checkout,
   then install root-owned copies. Never put secrets in Nix inputs: they enter
   the readable Nix store. Keep private machine identifiers off the public remote.

   ```sh
   cd ~/nix
   git add -- hardware/freya-lab{,-inputs}.nix
   git status --short --branch
   git diff --cached -- hardware
   nix flake check --no-update-lock-file --no-build
   sudo install -d -m 700 /etc/gitops /etc/gitops/hardware
   sudo install -m 600 /path/to/trusted.asc /etc/gitops/trusted.asc
   sudo install -m 600 hardware/freya-lab{,-inputs}.nix /etc/gitops/hardware/
   sudo nixos-rebuild switch --flake .#freya-lab
   sudo -l -U freya
   ```

   Repeat review and installation of local copies whenever host inputs change.
   The signed public commit authenticates shared code; the administrator
   approves local files separately. The service records their combined digest.
   A second private flake is unnecessary while those inputs are managed locally.

### Pull policy and promotion

| Branch | Use |
| --- | --- |
| `main` | Approved configuration. Both the timer and `upd` use this branch. |
| `testing` | Dependency updates and experiments. An administrator requests the exact signed tip manually, normally on `freya-lab`. |

`main` follows the committed `flake.lock`. If the current tip is unauthorized,
GitOps records a failure and leaves the existing generation in place.
Enroll contributor fingerprints in `trustedSigners` and separate release
keys in `approvers`. A contributor such as Freya signs the commit; a release
approver signs the annotated `promote-<full-SHA>` tag over that exact commit.
Only release keys explicitly listed in `directApprovers` can authorize their
own commits directly on `main`. Alex can use this for small trusted changes.
The host verifies the OpenPGP fingerprints and checks the promotion tag's
internal name, direct target and independent signer.

**Upstream migration (Alex):** Create `testing` from the merged `main` and
protect `main` against force-push and deletion. Require signed commits and use
review and checks for contributions; allow Alex's account to make the trusted
direct pushes. Limit creation of `promote-*` tags to release approvers and
block updates and deletion. Retire the previous deployment branch after all
consumers have moved. Remove old branch-selection and reboot settings from
local enrollment, and update any automation that requested lab tests using
the old source. The lab `request` command now selects `testing`.

To promote a tested contributor commit, review the exact SHA and publish it
to `main` together with its approval tag. With `origin` pointing to upstream
and permissions allowing that reviewed fast-forward:

```sh
git verify-commit "$revision"
git tag -s -u "$approver" -m "Approve $revision for main" "promote-$revision" "$revision"
git push --atomic origin "$revision:refs/heads/main" "refs/tags/promote-$revision"
```

If GitHub rules require a merge or squash that produces a different SHA,
validate and authorize the resulting signed commit too. Until then, hosts
report an unauthorized tip and stay on their current generation.

### Enroll a host

Import `self.nixosModules.gitops` in the host configuration if it isn't already
imported. Enable it explicitly with `gitops.enable = true`. Install the
reviewed public certificates and any local hardware inputs as above. Required
`hardwareFiles` must be under `hardware/` in Git or supplied from
`/etc/gitops/hardware`, never both. Set `healthUnits` to essential services;
`target` defaults to the current hostname and must match it.

- `repository` defaults to upstream for `main`. `testingRepository` separately
  enables manual `testing` requests; use upstream or the intended testing fork.
- `schedule` defaults to `null` (manual only). Set a systemd `OnCalendar`
  expression such as `"daily"` and enroll `approvers` to enable unattended
  pulls. Apply the reviewed enrollment configuration locally once.
- `devexmachina` uses `boot`: it prepares the next generation while the running
  desktop stays on its current generation. Reboot when convenient. A pending
  boot must be verified or rolled back before applying another revision.
- `freya-lab` uses `switch` with SSH confirmation, no schedule, and upstream
  `testing` by default. An enrollment with only `trustedSigners` can test
  `testing`; enroll the release keys too if the lab should deploy `main`.
- Future servers normally use `switch`, the module default. Use no schedule
  for hosts requiring SSH confirmation. `server-test` remains unenrolled.

On `devexmachina`, keep local enrollment in `hardware/devexmachina-gitops.nix`.
The file is a `gitops` attribute set, for example:

```nix
{
  enable = true;
  schedule = "daily";
  trustedSigners = [ "<contributor primary fingerprint>" ];
  approvers = [ "<Alex's release primary fingerprint>" ];
  directApprovers = [ "<Alex's release primary fingerprint>" ];
}
```

In the local checkout, mark the file with
`git add -N -- hardware/devexmachina-gitops.nix` so Nix can see it. Keep it
out of commits. Install its reviewed copy in `/etc/gitops/hardware` as
root, along with `/etc/gitops/trusted.asc` as above, before applying the
enrollment locally. The service copies that local policy into each checkout
so the timer and trust settings survive a deployment. On future hosts, put
enrollment in the tracked host configuration or use the same local-file
pattern and list the file in `hardwareFiles`.

For manual testing on `devexmachina`, explicitly configure
`testingRepository`, fetch its `testing` ref in your checkout, check the exact
SHA and use `sudo systemctl start "gitops-testing@$revision.service"`. The
host's `boot` policy still applies. Use the same command on other enrolled
hosts with testing enabled, or the limited SSH workflow below on the lab.

Each run uses one host-wide deployment lock and a disposable checkout under
`/var/lib/gitops`. It verifies the requested revision before evaluating and
building the host with lock updates disabled. GitOps records the revision and
local hardware digest, skips an already deployed match, and never reboots.

### Run a physical test

1. In a separate development checkout prepare the change, run the checks and
   builds above, review and publish the signed commit through the usual approval
   process. Verify `git rev-parse HEAD` matches the SHA from
   `git ls-remote origin refs/heads/testing` (use the configured testing remote).
2. From the enrolled client, in Bash:

   ```sh
   revision=$(git rev-parse HEAD)
   lab=(ssh -S none -o StrictHostKeyChecking=yes -o BatchMode=yes freya-lab)
   admin='sudo -n /run/current-system/sw/bin/gitops'
   printf '%s\n' "$revision" | "${lab[@]}" "$admin request"
   "${lab[@]}" "journalctl -b -u gitops-testing@$revision.service --no-pager -n 50"
   ```

   The request queues a service. Wait for `confirming` with the exact SHA,
   or inspect `failed`/`unchanged`. A test first arms an independent rollback
   timer, then uses `switch-to-configuration test` without changing the boot
   default. The timer starts **before activation**, normally for five minutes.
3. Open **new, non-multiplexed connections** to check reachability and health:

   ```sh
   "${lab[@]}" 'hostname; systemctl is-active sshd NetworkManager greetd; systemctl --failed'
   "${lab[@]}" 'journalctl -b -u sshd -u NetworkManager -u greetd --no-pager -n 60'
   "${lab[@]}" 'umbriel config validate && noctalia config validate'
   ```

   Confirm only if the expected host and all checks pass. Use a new connection
   after readiness; confirmation persists the tested generation for boot.

   ```sh
   printf '%s\n' "$revision" | "${lab[@]}" "$admin confirm"
   ```

   If anything fails, **instead** run `"${lab[@]}" "$admin rollback"` or
   leave the test unconfirmed. When SSH breaks the host-local timer restores
   the previous system. Reconnect and verify. Check `journalctl -b -u 'gitops*'`
   and, at the console, `sudo cat /var/lib/gitops/result.json`. An explicit
   rollback also works after confirmation. A kernel hang, bad boot or lost
   network may still require console recovery via the previous boot entry.
   `boot` deployments are pending until the next boot and service health check.
4. Report the full SHA, input digest, activation/rollback status, checks run
   and remaining observations. Over SSH, validators test configuration only.
   In an active lab session check Umbriel outputs, Noctalia, session logs
   (`journalctl --user -b`), notifications and shortcuts. Ask a person to check
   actual rendering, audio quality, charging, lid, external displays, USB,
   YubiKey touch and cold boot. Do not infer these from unit status.

### Deployment status and recovery

Use `systemctl list-timers gitops.timer gitops-verify.timer`,
`journalctl -u 'gitops*.service'` and `sudo cat /var/lib/gitops/result.json`.
The result file shows the latest outcome; use the journal for previous attempts
and errors. Fetch, signature and build failures leave the running system and
boot selection in place. Correct the cause and retry with `upd`.

If activation is interrupted or a boot reports `boot-unhealthy`, inspect the
journal and use `sudo gitops rollback` to restore the saved generation. This
also cancels a pending boot while the previous system is still running. If the
host cannot boot or be reached, select the previous generation at the console
and inspect the state before trying another deployment.

On an enrolled desktop, Noctalia adds the read-only **GitOps status** widget.
It hides when the tracked generation matches `main` and nothing is pending.
Hover to see short revisions and check times. A current ahead comparison adds
an incoming commit count. Click the widget to toggle the changelog panel;
select a commit with a description to expand it. The panel shows the exact
pair, whether the histories diverged, and up to the latest 20 incoming commits.
A prepared boot compares the selected candidate, which can differ from both
the running generation and the `main` tip. Neither the count nor the changelog
verifies signatures or deployment approval.
After a manual rebuild GitOps may not recognize the selected generation; the
widget reports that explicitly instead of assuming it is up to date.

The collector checks the configured `main` every 15 minutes and after network
connectivity returns. It uses GitHub's unauthenticated Compare API for exact
revisions and caches successful pairs. API limits, oversized responses, or
revisions missing from the configured repository can leave counts unknown
even when the `main` revision was checked successfully. Local
deployment and generation changes refresh `/run/gitops-status/status.json`
without polling Git or the API; a newly selected pair can wait until the next
remote poll. Offline or stale snapshots show no current count or changelog,
but a locally known pending reboot stays visible.
Inspect `gitops-status-poll.timer` and `journalctl -u gitops-status-poll.service`
if the remote status is unavailable. Use the existing `upd` workflow or reboot
manually when appropriate. Opening the panel or expanding an entry does not
perform a network request or run a command.

## Authentication and recovery

- Noctalia Greeter uses `greetd`, whose PAM stack delegates to `login`.
  The pinned Noctalia locker also uses `login`. Under the default policy,
  `login` and `sudo` accept a mapped U2F token as an alternative to the
  password. There is no `nouserok`.
  Run `enroll-auth-key` once as **alexpado**, without sudo. It refuses to
  overwrite any existing mapping. For another key, back up the mapping privately
  and follow `man pamu2fcfg` for an additional device. Keep a console open
  while testing both methods. On the lock screen, press Enter with the field
  empty to start PAM, then touch the mapped key. PAM still requires a valid
  credential. Removing a Yubico USB device requests a session
  lock. The `yubikey`, `lock-on-removal` and `fido-unlock` imports are independent.
- `disks/uefi-luks-btrfs.nix` retains LUKS2 for encrypted hosts. The lab has
  no disk-unlock input; PAM authentication is independent of disk encryption.
- For a broken desktop, use a TTY, `journalctl -b -u greetd` and
  `journalctl --user -b -u umbriel`. Boot a previous generation from the
  systemd-boot menu or run `sudo nixos-rebuild switch --rollback`.
  For an unbootable laptop, boot the ISO, verify the disk again, then use
  **mount only**: `nix run .#disko -- --mode mount --flake .#freya-lab`.
  Check `findmnt -R /mnt`, then `nixos-enter --root /mnt` for repairs or
  reinstall the known-good flake on the mounted filesystems. Generation
  rollback cannot undo formatting, lost keys or changes to home data.

### Workstation MFA prototype (`freya-lab` only)

The prototype is off by default. Keep `devexmachina` on the existing policy.
On an opted-in lab, Greeter and TTY login require the account password first,
then a YubiKey touch or a separately prompted TOTP or one-time recovery code.
The password is available to GNOME Keyring before the second factor runs. The
Login keyring must already use the account password.

**Lock-screen limitation:** Noctalia 5.8.0’s locker supplies one password to
PAM and cannot display a second secret prompt. It uses the same fail-closed
stack, so it cannot unlock with TOTP or a recovery code. A YubiKey flow that
needs a separate PIN prompt may also fail there. Test only with another
administrator session open. If you have only your phone, use it for Greeter
or TTY login; it cannot unlock an already locked Noctalia session. The
prototype disables the locker's fingerprint and grace-period shortcuts in
the managed configuration; remove any local overrides for those settings on
the lab. `sudo`, SSH and disk unlock retain their original policies.

#### Enroll before enabling

1. Use a private lab console and verify you know the account's non-empty
   password. As `alexpado`, keep the existing
   `~/.config/Yubico/u2f_keys` you enrolled on **this host**, or generate one
   with `enroll-auth-key`. The MFA stack uses a separate root-controlled copy
   of that public key mapping; the original stays in use for `sudo`. If
   `XDG_CONFIG_HOME` is set, use its `Yubico/u2f_keys` instead.

   ```sh
   sudo install -d -o root -g root -m 0755 /var/lib/workstation-mfa
   sudo install -d -o root -g root -m 0700 /var/lib/workstation-mfa/totp
   sudo install -o root -g root -m 0644 \
     "${XDG_CONFIG_HOME:-$HOME/.config}/Yubico/u2f_keys" \
     /var/lib/workstation-mfa/u2f_keys
   ```

2. From the repository root, provision a root-owned TOTP file named for the
   account. This example generates the seed locally, requires time-based
   codes, limits retries and generates five single-use recovery codes.
   Scan the terminal QR or manually enter the seed in an offline Android TOTP
   app. Confirm that the phone and lab have the correct time. Do not copy the
   output to a transcript or screenshot.

   ```sh
   tool=$(nix build --no-link --print-out-paths --no-update-lock-file \
     --inputs-from . nixpkgs#google-authenticator)
   sudo "$tool/bin/google-authenticator" --time-based --disallow-reuse \
     --rate-limit=3 --rate-time=30 --window-size=3 --emergency-codes=5 \
     --secret=/var/lib/workstation-mfa/totp/alexpado
   sudo stat -c '%U:%G %a %n' /var/lib/workstation-mfa/totp/alexpado
   ```

   The file must be `root:root` with mode `0600`. Keep the seed and recovery
   codes out of Git and the Nix store. Keep the codes offline in a private
   location separate from the phone; they still require the account password.
   Leave grace-period options unset. The module needs to update the file
   after a code is used.

3. Keep an existing administrator shell open on another TTY. Record the
   current generation with `readlink -f /run/current-system`. Add `mfa = true;`
   to `hardware/freya-lab-inputs.nix`, review the local diff, and run
   `nixos-rebuild build --flake .#freya-lab`. At the lab console only, use
   `sudo nixos-rebuild test --flake .#freya-lab` to try the configuration
   without changing the boot default. This can restart the graphical
   session; do not rely on that session for recovery.

#### Physical acceptance and recovery

- On a separate TTY and at Greeter, verify password plus YubiKey, password
  plus phone code with the key removed, and phone fallback after an
  unsuccessful key attempt. An incorrect password should stop before any
  second factor prompt. A password alone must fail.
- Confirm that a Greeter login unlocks the existing Login keyring without
  an additional keyring prompt. Verify the supported locker path with a
  YubiKey before using it. Greeter allows 90 seconds per greetd reply. The
  pinned `pam_u2f` has no configurable touch timeout; time the unattended
  touch and fallback on the actual key, and record any watchdog failure.
- If a test fails, use the retained administrator shell to set `mfa = false;`
  and reapply the previous configuration, or reboot into the previous
  generation. If you cannot log in, select the previous generation in the
  boot menu. From recovery media, mount the existing filesystems without
  formatting, use `nixos-enter`, and repair the factor files or remove the
  opt-in from the local checkout before rebuilding. Do not add a PAM bypass.
- For a lost YubiKey, use password plus TOTP or a recovery code at Greeter or
  TTY, then remove the lost key's mapping, register its replacement, and
  update both the user and administrator copies. For a lost phone, log in
  with the YubiKey or a recovery code, then generate a fresh TOTP seed and
  recovery codes in a new private file. Replace the active file as
  administrator after checking ownership and permissions; discard the old
  seed and unused old codes.

## Desktop and migration notes

Umbriel starts Noctalia once. Workstations use UPower for battery level
and charging status. Noctalia provides the bar, notifications,
wallpaper picker, launcher, lock and polkit prompts. GNOME Keyring provides
Secret Service. Use Seahorse to make **Login** the default collection. A
password login can unlock it via PAM; a token-only login may require manual
keyring unlock. Personal signing and sync belong on `devexmachina` only.
Noctalia GUI overrides in `~/.local/state/noctalia/settings.toml`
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

On `devexmachina` only, import a private WireGuard profile from outside the checkout with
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

## Machine profiles and optional programs

Hosts explicitly import the base, workstation, or server profile. Profiles
provide machine infrastructure. `modules/tags/` maps `desktop`, `developer`,
and `gaming` to optional program capabilities from `modules/programs/`.
`modules/users/` records each user's selections. For an existing `example`
account, a workstation can allow a bundle and override individual defaults:

```nix
machine.tags = [ "desktop" "developer" ];
machine.programs.vial.enable = false;
users.users.example.programs.kate.enable = true;
```

Both enable options default to `false`. A tag sets machine defaults; a package
is added to the user's packages only if the machine allows it, the account is
enabled, and the user requests it. Vial also needs host-wide udev integration:
it uses the packaged `uaccess` rule and a matching `MODE="0660"` ACL-mask
correction, without assigning access to a named account. Package visibility
doesn't grant or restrict device access.

`devexmachina` and `freya-lab` (including the lab fixture) select all three
tags. `alexpado` selects the desktop application collection, Moonlight, and
Vial on both; Godot Mono, .NET 8, and the `cutmedia`/`convertmedia` wrappers are
allowed only on `devexmachina`. `freya` selects OpenCode and GitHub CLI on both.
`server-test` has no tags or optional selections and retains its SSH and nginx
services. The plain workstation VM uses the workstation profile without an
application bundle.

Existing shared applications with no declared owner keep their current
availability. This includes Firefox with its NixOS policy and wrapper,
Spicetify with the existing theme and extensions, the system Flatpak install
of osu!, and `wdisplays` on `devexmachina`. OpenTabletDriver keeps its native
driver, udev, and session integration. The existing shared workstation
utilities and development toolchain, including the global `gh` installation,
also remain available. Docker and libvirt are host facilities with their
existing configuration and permissions.

## Optional Pi-hole monitor

The monitor targets [Pi-hole Docker 2026.12.0](https://github.com/pi-hole/docker-pi-hole/releases/tag/2026.12.0)
(Core v6.7, FTL v6.9.1, Web v6.6.2) and the repository's pinned Noctalia 5.8.0.
The `pihole-widget` flake check runs plugin lint and deterministic service,
resolver, and UI fixtures without contacting a Pi-hole.

On a workstation that uses Noctalia, set `desktop.pihole.enable = true;` to
package the local plugin and add its bar widget. It is off by default. In
**Settings → Plugins → Pi-hole monitor**, configure the HTTPS **origin** (for
example `https://dns.example.net` or `https://dns.example.net:8443`, without
`/api` or credentials), and list the Pi-hole's actual LAN/VPN resolver IP
addresses. The HTTPS endpoint needs a trusted certificate for that hostname.
Enter IPv4 or IPv6 literals; scope an IPv6 link-local address with `%interface`.
The bar metric, polling interval, and hide-when-unreachable option are also
local plugin settings.

On Pi-hole v6, generate an **application password** in the web interface's
API settings. Leave `webserver.api.app_sudo` disabled (`false`, the default).
In a terminal in your own unlocked desktop session, store that password in
Secret Service:

```sh
secret-tool store --label='Noctalia Pi-hole monitor' \
  application alexpado-pihole origin https://dns.example.net
```

Enter the application password at the prompt. Replace the example origin
with the one you configured: use lowercase for the hostname, omit the
trailing slash and the default `:443`, and keep any non-default port. Do not
put the password in the command, in shell history, in Nix, or in Noctalia
settings. For a different origin, enroll a separate entry. To remove an
entry locally, run `secret-tool clear application alexpado-pihole origin
https://dns.example.net` with the matching origin. A locked keyring produces
a separate status; unlock it normally and the monitor will retry. An
authentication failure can also mean the application password was rotated.

One background plugin entry owns the HTTPS session. It reads Pi-hole v6's
summary and blocking state every 30 seconds by default and aggregate
`/api/history` every five minutes. The history graph spans the samples FTL
actually returns (up to 24 hours); `webserver.api.maxHistory` can shorten that
window. Active clients means clients seen in the last 24 hours, as reported
by FTL. The monitor retries with backoff and labels retained statistics as
stale. It never requests query logs or per-client history. Clicking the
widget only opens or closes the details panel.

**Local DNS** is independent of HTTPS and refreshes about every ten seconds.
With this workstation profile's
NetworkManager `default` mode and `resolvconf`, the monitor reads the final
direct nameserver list used by libc, after DNS priorities and other inputs
have been applied. With a recognized systemd-resolved configuration it reads
active link and global DNS, default routes, and routing domains. It shows
Pi-hole only for identifiable default DNS with no known non-Pi-hole
routing scopes. A mix of resolvers or a Pi-hole-only split domain is reported
as mixed; an unfamiliar stub or ambiguous routing is unknown. This does
not test DNS connectivity or observe individual queries, browser DoH, or
application-specific resolvers.

It is normal to see live Pi-hole statistics and **Other resolvers** while
travelling. If your local DNS readout is unexpected, check the panel's
resolver addresses and routing domains against your local resolver
configuration. If the API reports a TLS failure, check the endpoint name
and certificate chain rather than disabling verification. TLS diagnostics
do not send credentials, and transport failures without a clear diagnosis
are reported as unreachable. Keep Pi-hole's DNS
port private to your LAN/VPN; the monitor only needs HTTPS to show statistics.

## Routine rebuilds and maintenance

| Zsh alias | What it does |
| --- | --- |
| `bld` | From the root of your local checkout, switch the current host with `sudo nixos-rebuild switch --flake ".#$(hostname -s)"`. Includes local changes to tracked or staged files. |
| `upd` | Start `gitops@latest.service` on an enrolled host, using the same approved `main` path as the timer. |
| `updpkgs` | Update the checkout's `flake.lock` with `nix flake update`; leaves deployment, commit and push to you. |
| `cln` | Run native maintenance now with `sudo systemctl start nix-gc.service`. |
| `opt` | Manually deduplicate the store with `sudo nix-store --optimise`. |

For dependency updates, work on `testing`, review `git diff -- flake.lock`,
evaluate the flake and test the intended host before promoting it. Use
`nix flake update nixpkgs` to update just `nixpkgs`. Keep state versions
independent of input updates.

The shared NixOS profile runs native garbage collection weekly, catches up
after missed runs, and removes generations older than seven days according to
Nix's age-based rules. Hosts can override `nix.gc`. The running/system profile,
the GitOps build's output link and its saved rollback profile protect the
closures GitOps needs. Store optimisation is manual.

To rebuild an older configuration, check out its recorded revision in a
separate worktree (`git worktree add --detach /path/to/recovery "$revision"`).
Supply the matching reviewed local hardware files if needed and stage them so
Nix sees them. From that worktree, use
`nix flake check --no-update-lock-file --no-build` and
`nixos-rebuild build --no-update-lock-file --flake ".#$(hostname -s)"`.
This uses that revision's committed lock and works while its dependencies
are still available. Inspect the result before selecting it for activation.

To add a host, put its plain scan in `hardware/` and an explicit disk function
in `disks/` only for new installations. Add `modules/hosts/<name>/host.nix`
declaring `flake.nixosConfigurations.<name>` with `inputs.nixpkgs.lib.nixosSystem`.
Import the scan, one profile, users and selected features. Set hostname,
initial state version, boot and local policy there. Only flake-parts modules
belong under the auto-imported `modules/` tree. Add the new files to Git,
extend isolation checks and build the new output before deployment.

## Physical acceptance checklist

- [ ] Unattended lab cold boot (disk unlock only on encrypted hosts), console/password recovery,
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
