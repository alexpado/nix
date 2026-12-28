{ inputs, ... }:
{
  flake.nixosModules.apps = { pkgs, ... }: {
    users.users.alexpado.packages = with pkgs; [
      appflowy
      bitwarden-desktop
      blanket
      ffmpeg
      gimp-with-plugins
      inkscape
      kdePackages.kate
      moonlight-qt
      mpv
      nextcloud-client
      obs-studio
      onlyoffice-desktopeditors
      scrcpy
      thunderbird-bin
      vesktop
      vlc
    ];
  };

  flake.nixosModules.vial = { pkgs, ... }: {
    services.udev = {
      packages = [ pkgs.vial ];
      extraRules = ''
        KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{serial}=="*vial:f64c2b3c*", MODE="0660"
      '';
    };

    environment.systemPackages = [ pkgs.vial ];
    users.groups.plugdev.members = [ "alexpado" ];
  };

  flake.nixosModules.firefox.programs.firefox.enable = true;
  flake.nixosModules.tablet.hardware.opentabletdriver.enable = true;
  flake.nixosModules.vial = { pkgs, ... }: {
    services.udev.packages = [ pkgs.vial ];
    environment.systemPackages = [ pkgs.vial ];
    users.groups.plugdev.members = [ "alexpado" ];
  };

  flake.nixosModules.osu = {
    imports = [ inputs.nix-flatpak.nixosModules.nix-flatpak ];
    services.flatpak = {
      enable = true;
      packages = [ "sh.ppy.osu" ];
    };
  };

  flake.nixosModules.spicetify =
    { pkgs, ... }:
    let
      spice = inputs.spicetify-nix.legacyPackages.${pkgs.stdenv.hostPlatform.system};
    in
    {
      imports = [ inputs.spicetify-nix.nixosModules.default ];
      programs.spicetify = {
        enable = true;
        theme = spice.themes.matte;
        enabledExtensions = with spice.extensions; [
          oneko
          hidePodcasts
        ];
      };
    };
}
