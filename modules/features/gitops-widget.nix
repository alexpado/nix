{
  flake.nixosModules.gitops-widget =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      config = lib.mkIf (config.gitops.enable or false) {
        desktop.localPlugins.gitops = pkgs.runCommand "noctalia-gitops-plugin" { } ''
          mkdir -p "$out"
          cp -r ${./gitops-widget} "$out/gitops"
        '';
      };
    };
}
