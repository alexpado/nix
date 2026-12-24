{ device }:
import ./uefi-btrfs-layout.nix {
  inherit device;
  encrypted = false;
}
