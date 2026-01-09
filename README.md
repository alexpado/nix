# Akio's NixOS Configuration

## FIDO Configuration

### Enroll with KDE

```
nix-shell -p pam_u2f
mkdir -p ~/.config/Yubico
pamu2fcfg -u $USER > ~/.config/Yubico/u2f_keys
exit
```

### Enroll for LUKS

> Replace the disk UUID in the command below

```
sudo systemd-cryptenroll --fido2-device=auto /dev/disk/by-uuid/22b7c406-94d0-49cb-bb5a-a3d8fb0f67e8
```