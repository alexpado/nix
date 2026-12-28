{ self, ... }:
{
  flake.nixosModules.base = { lib, ... }: {
    imports = [ self.nixosModules.program-capabilities ];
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
