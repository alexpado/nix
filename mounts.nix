{ config, lib, pkgs, ... }:

{
  fileSystems."/home/alexpado/Nextcloud" = {
    device = "/dev/disk/by-uuid/764ef576-d6f8-483b-9b27-448e1ee1eb66";
    fsType = "btrfs";
    options = [
      "defaults"
      "compress=zstd" # Btrfs optimization
      "user"          # Allows the user to have some control
    ];
  };

  fileSystems."/tmp" = {
    device = "tmpfs";
    fsType = "tmpfs";
    options = [ "mode=1777" "size=4G" ];
  };

  systemd.tmpfiles.rules = [
    "d /home/alexpado/Nextcloud 0755 alexpado users -"
  ];
}
