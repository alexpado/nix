{ inputs, ... }:
{
  flake.nixosModules.umbriel =
    {
      config,
      pkgs,
      lib,
      midnight,
      ...
    }:
    let
      outputs = config.desktop.outputs;
      workspaces = {
        "1" = {
          name = "dashboard";
          home = "panel";
        };
        "2" = {
          name = "discord";
          home = "panel";
        };
        "3" = {
          name = "music";
          home = "panel";
        };
        "4" = {
          name = "console";
          home = "secondary";
        };
        "5" = {
          name = "code";
          home = "main";
        };
        "6" = {
          name = "browsing";
          home = "secondary";
        };
        "7" = {
          name = "7";
        };
        "8" = {
          name = "8";
        };
        "9" = {
          name = "moonlight";
          home = "main";
        };
        "0" = {
          name = "bitwarden";
          home = "panel";
        };
      };
      workspaceKeys = lib.mapAttrsToList (
        key: ws:
        let
          target = ws.name + lib.optionalString (!(ws ? home)) " --create";
        in
        {
          "Mod+${key}" = "workspace-switch ${target}";
          "Mod+Shift+${key}" = "window-move-to-workspace ${target}";
        }
      ) workspaces;
      terminal = inputs.wrapper-modules.wrappers.alacritty.wrap {
        inherit pkgs;
        settings = {
          colors = {
            inherit (midnight) normal bright;
            primary = {
              inherit (midnight) background;
              foreground = midnight.normal.white;
            };
            cursor = {
              text = midnight.background;
              cursor = midnight.normal.cyan;
            };
          };
          window.padding = {
            x = 8;
            y = 8;
          };
          cursor.style = {
            shape = "Beam";
            blinking = "On";
          };
        };
      };
      settings = {
        general = {
          autostart = [ "noctalia-start" ];
          show_cheatsheet = false;
          xwayland = true;
        };
        layout = {
          mode = "dwindle";
          gap = 8;
          dwindle.preserve_split = true;
        };
        appearance = {
          border_width = 0;
          corner_radius = 8;
          shadow.enabled = false;
          blur.enabled = false;
        };
        animation.enabled = false;
        colors = {
          inherit (midnight) background;
          text_primary = midnight.normal.white;
          accent_primary = midnight.normal.cyan;
          accent_secondary = midnight.bright.cyan;
        };
        input = {
          keyboard = { inherit (config.services.xserver.xkb) layout variant; };
          touchpad.natural_scroll = false;
        };
        workspace = lib.concatLists (
          lib.mapAttrsToList (
            key: ws:
            lib.optional (ws ? home) (
              {
                inherit (ws) name;
                order = if key == "0" then 10 else lib.toInt key;
              }
              // lib.optionalAttrs (outputs ? ${ws.home}) {
                home_output = outputs.${ws.home};
              }
            )
          ) workspaces
        );
        keybinds = lib.mergeAttrsList workspaceKeys // {
          "Mod+K" = "spawn alacritty";
          "Mod+E" = "spawn nemo";
          "Mod+C" = {
            action = "window-close";
            repeat = false;
          };
          "Mod+V" = "window-toggle-floating";
          "Mod+J" = "layout-toggle-split";
          "Mod+R" = "spawn noctalia msg panel-toggle launcher";
          "Mod+L" = "spawn noctalia msg session lock";
          "Mod+Left" = "window-focus-or-output-left";
          "Mod+Right" = "window-focus-or-output-right";
          "Mod+Up" = "window-focus-or-output-up";
          "Mod+Down" = "window-focus-or-output-down";
          "Mod+Shift+S" = "spawn noctalia msg screenshot-region";
        };
      };
    in
    {
      options.desktop.outputs = lib.mkOption {
        type = lib.types.attrsOf lib.types.nonEmptyStr;
        default = { };
        description = "Umbriel monitor identities keyed by panel, main or secondary.";
      };
      config = {
        assertions = [
          {
            assertion = lib.all (
              key:
              builtins.elem key [
                "panel"
                "main"
                "secondary"
              ]
            ) (builtins.attrNames outputs);
            message = "Unknown desktop output role.";
          }
        ];
        programs.umbriel.enable = true;
        environment.systemPackages = [
          terminal
          pkgs.nemo
        ];
        environment.etc."xdg/umbriel/config.toml".source =
          (pkgs.formats.toml { }).generate "umbriel.toml"
            settings;
      };
    };
}
