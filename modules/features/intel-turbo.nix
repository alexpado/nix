{
  flake.nixosModules.intel-turbo =
    { pkgs, ... }:
    let
      helper = pkgs.writeShellScript "set-intel-turbo" (builtins.readFile ./turbo/set-state.sh);
    in
    {
      security.sudo.extraRules = [
        {
          users = [ "alexpado" ];
          runAs = "root";
          commands =
            map
              (state: {
                command = "${helper} ${state}";
                options = [ "NOPASSWD" ];
              })
              [
                "0"
                "1"
              ];
        }
      ];
      desktop.localPlugins.turbo = pkgs.runCommand "noctalia-plugins" { } ''
        mkdir -p "$out/turbo"
        cp ${./turbo/plugin.toml} "$out/turbo/plugin.toml"
        substitute ${./turbo/widget.luau} "$out/turbo/widget.luau" --replace-fail '@helper@' '${helper}'
      '';
    };
}
