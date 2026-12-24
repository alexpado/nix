{
  flake.nixosModules.base = { lib, ... }: {
    nix.settings.experimental-features = [
      "nix-command"
      "flakes"
    ];
    nix.gc = {
      automatic = lib.mkDefault true;
      dates = lib.mkDefault "weekly";
      persistent = lib.mkDefault true;
      options = lib.mkDefault "--delete-older-than 7d";
    };
    networking.firewall.enable = true;
    time.timeZone = "Europe/Paris";
    i18n.defaultLocale = "en_US.UTF-8";
  };
}
