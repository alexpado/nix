{
  flake.nixosModules.machine-tags =
    { config, lib, ... }:
    let
      capabilities = {
        desktop = [
          "appflowy"
          "bitwarden"
          "blanket"
          "ffmpeg"
          "gimp"
          "inkscape"
          "kate"
          "mpv"
          "nextcloud"
          "obs"
          "onlyoffice"
          "scrcpy"
          "thunderbird"
          "vesktop"
          "vial"
          "vlc"
        ];
        developer = [
          "gh"
          "opencode"
        ];
        gaming = [ "moonlight" ];
      };
    in
    {
      options.machine.tags = lib.mkOption {
        type = lib.types.listOf (lib.types.enum (builtins.attrNames capabilities));
        default = [ ];
        description = "Optional program capabilities available on this machine.";
      };

      config = lib.mkMerge (
        lib.mapAttrsToList (
          tag: programs:
          lib.mkIf (builtins.elem tag config.machine.tags) {
            machine.programs = lib.genAttrs programs (_: {
              enable = lib.mkDefault true;
            });
          }
        ) capabilities
      );
    };
}
