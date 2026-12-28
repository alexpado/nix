{ inputs, ... }:
{
  flake.nixosModules.firefox.programs.firefox.enable = true;
  flake.nixosModules.tablet.hardware.opentabletdriver.enable = true;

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
