{
  flake.nixosModules.base = {
    nix.settings.experimental-features = [
      "nix-command"
      "flakes"
    ];
    networking.firewall.enable = true;
    time.timeZone = "Europe/Paris";
    i18n.defaultLocale = "en_US.UTF-8";
  };
}
