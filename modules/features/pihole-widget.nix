{
  flake.nixosModules.pihole-widget =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      helper =
        pkgs.runCommandCC "noctalia-pihole-helper"
          {
            nativeBuildInputs = [ pkgs.pkg-config ];
            buildInputs = [
              pkgs.curl
              pkgs.glib
              pkgs.json-glib
              pkgs.libsecret
            ];
          }
          ''
            mkdir -p "$out/bin"
            cc -std=gnu11 -Wall -Wextra -Werror \
              $(pkg-config --cflags gio-2.0 json-glib-1.0 libsecret-1 libcurl) \
              ${./pihole-widget/helper.c} \
              $(pkg-config --libs gio-2.0 json-glib-1.0 libsecret-1 libcurl) \
              -o "$out/bin/pihole-helper"
          '';
    in
    {
      options.desktop.pihole.enable = lib.mkEnableOption "the read-only Noctalia Pi-hole monitor";

      config = lib.mkIf config.desktop.pihole.enable {
        desktop.localPlugins.pihole = pkgs.runCommand "noctalia-pihole-plugin" { } ''
          mkdir -p "$out/pihole"
          cp ${./pihole-widget}/*.luau ${./pihole-widget}/plugin.toml "$out/pihole/"
          cp -r ${./pihole-widget}/translations "$out/pihole/translations"
          ln -s ${helper}/bin/pihole-helper "$out/pihole/pihole-helper"
        '';
        environment.systemPackages = [ pkgs.libsecret ];
      };
    };
}
