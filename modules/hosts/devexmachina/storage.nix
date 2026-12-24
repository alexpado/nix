{
  flake.nixosModules.devexmachina-storage = { pkgs, ... }: {
    environment.systemPackages = with pkgs; [
      btrfs-progs
      ntfs3g
    ];

    fileSystems."/home/alexpado/Nextcloud" = {
      device = "/dev/disk/by-uuid/764ef576-d6f8-483b-9b27-448e1ee1eb66";
      fsType = "btrfs";
      options = [
        "defaults"
        "compress=zstd" # Btrfs optimization
        "user" # Allows the user to have some control
      ];
    };

    systemd.tmpfiles.rules = [
      "d /home/alexpado/Nextcloud 0755 alexpado users -"
    ];
    systemd.user.services.nextcloud = {
      wantedBy = [ "graphical-session.target" ];
      partOf = [ "graphical-session.target" ];
      unitConfig = {
        ConditionUser = "alexpado";
        ConditionPathIsMountPoint = "/home/alexpado/Nextcloud";
      };
      serviceConfig.ExecStart = "${pkgs.nextcloud-client}/bin/nextcloud --background";
    };
  };
}
