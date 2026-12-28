{ inputs, self, ... }:
{
  flake.nixosModules.noctalia =
    {
      config,
      pkgs,
      lib,
      midnight,
      ...
    }:
    let
      plugins = config.desktop.localPlugins;
      pluginNames = builtins.attrNames plugins;
      pluginId = name: "alexpado/${name}";
      pluginSource = pkgs.linkFarm "noctalia-local-plugins" (
        map (name: {
          inherit name;
          path = "${plugins.${name}}/${name}";
        }) pluginNames
      );

      defaults = builtins.fromTOML (builtins.readFile ./noctalia-defaults.toml);

      startup = pkgs.writeShellApplication {
        name = "noctalia-start";

        runtimeInputs = with pkgs; [
          systemd
          coreutils
        ];

        text = ''
          while (( SECONDS < 10 )); do
           if [[ "$(busctl --user --timeout=1s get-property \
             org.freedesktop.secrets \
             /org/freedesktop/secrets/aliases/default \
             org.freedesktop.Secret.Collection \
             Locked 2>/dev/null)" == "b false" ]]; then

               echo "Keyring ready after $SECONDS seconds" \
                 | systemd-cat -t noctalia-startup || true

               exec ${shell}/bin/noctalia
            fi
            sleep 0.25
          done

          echo "Keyring readiness timed out; starting Noctalia anyway" \
            | systemd-cat -t noctalia-startup || true

          exec ${shell}/bin/noctalia
        '';
      };

      shell = inputs.wrapper-modules.wrappers.noctalia.wrap {
        inherit pkgs;
        colors = {
          version = 2;
          base = "Blue Midnight";
          dark = with midnight; {
            primary = normal.cyan;
            on_primary = background;
            secondary = bright.cyan;
            on_secondary = background;
            tertiary = bright.green;
            on_tertiary = background;
            error = bright.red;
            on_error = background;
            surface = background;
            on_surface = normal.white;
            surface_container = "#252e33";
            on_surface_variant = "#b0c2ca";
            outline_variant = "#48606a";
            hover = "#30424b";
            on_hover = bright.white;
            terminal = {
              inherit (midnight) normal bright background;
              foreground = midnight.normal.white;
              cursor = midnight.normal.cyan;
              cursor_text = midnight.background;
              selection_fg = midnight.background;
              selection_bg = midnight.normal.cyan;
            };
          };
        };
        settings = lib.recursiveUpdate defaults (
          {
            lockscreen = {
              allow_empty_password =
                !(config.workstationMfa.enable or false) && config.security.pam.services.login.u2f.enable;
            }
            // lib.optionalAttrs (config.workstationMfa.enable or false) {
              fingerprint = false;
              grace_period_seconds = 0;
            };

            wallpaper.default.path = "${../../../assets/wallpapers/wallpaper-05.png}";

            bar.default.start = lib.filter (
              widget:
              !(builtins.elem widget [
                "turbo"
                "gitops"
                "pihole"
              ])
              || builtins.hasAttr widget plugins
            ) defaults.bar.default.start;
          }
          // lib.optionalAttrs (plugins != { }) {
            widget = lib.genAttrs pluginNames (name: {
              type = "${pluginId name}:${name}";
              enabled = true;
            });

            plugins = {
              enabled = lib.unique ((defaults.plugins.enabled or [ ]) ++ map pluginId pluginNames);
              source = (defaults.plugins.source or [ ]) ++ [
                {
                  name = "system";
                  kind = "path";
                  location = "${pluginSource}";
                  enabled = true;
                }
              ];
            };
          }
        );
      };
    in
    {
      imports = with self.nixosModules; [
        gitops-widget
        pihole-widget
      ];

      options.desktop.localPlugins = lib.mkOption {
        type = lib.types.attrsOf lib.types.package;
        default = { };
        description = "Local Noctalia plugin sources, keyed by their name in the alexpado namespace.";
      };
      config = {
        services.upower.enable = true;
        system.build.noctalia = shell;
        environment.systemPackages = [
          shell
          startup
        ];
      };
    };
}
