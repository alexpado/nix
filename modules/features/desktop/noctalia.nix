{ inputs, ... }:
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
      plugin = config.desktop.turboPlugin;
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
        settings = {
          shell = {
            polkit_agent = true;
            setup_wizard_enabled = false;
          };
          theme = {
            source = "custom";
            custom_palette = "custom";
            mode = "dark";
          };
          notification.enable_daemon = true;
          lockscreen = {
            enabled = true;
            lock_before_suspend = true;
            # Let Enter start PAM for a token-only unlock under the legacy policy.
            allow_empty_password =
              !(config.workstationMfa.enable or false) && config.security.pam.services.login.u2f.enable;
            transition = [ ];
          }
          // lib.optionalAttrs (config.workstationMfa.enable or false) {
            fingerprint = false;
            grace_period_seconds = 0;
          };
          wallpaper = {
            enabled = true;
            fill_color = midnight.background;
          };
          bar = {
            order = [ "default" ];
            default = {
              position = "top";
              start = [
                "launcher"
                "workspaces"
              ];
              center = [ "clock" ];
              end = [
                "tray"
                "notifications"
                "network"
                "volume"
                "brightness"
                "battery"
              ]
              ++ lib.optional (plugin != null) "turbo"
              ++ [
                "control-center"
                "session"
              ];
            };
          };
          widget = {
            network.vpn_status = "both";
          }
          // lib.optionalAttrs (plugin != null) {
            turbo.type = "alexpado/turbo:turbo";
          };
        }
        // lib.optionalAttrs (plugin != null) {
          plugins = {
            enabled = [ "alexpado/turbo" ];
            source = [
              {
                name = "system";
                kind = "path";
                location = "${plugin}";
                enabled = true;
              }
            ];
          };
        };
      };
    in
    {
      options.desktop.turboPlugin = lib.mkOption {
        type = lib.types.nullOr lib.types.package;
        default = null;
        description = "Local plugin source for the Intel Turbo widget.";
      };
      config = {
        services.upower.enable = true;
        system.build.noctalia = shell;
        environment.systemPackages = [ shell ];
      };
    };
}
