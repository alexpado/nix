{
  config,
  inputs,
  lib,
  ...
}:
let
  stateVersion = inputs.nixpkgs.lib.trivial.release;
in
{
  options.installTargets = lib.mkOption {
    type = lib.types.attrsOf lib.types.attrs;
    default = { };
    description = "Hosts that explicitly support preparing a fresh installation.";
  };

  config.flake.lib.installTargets = lib.mapAttrs (_: target: {
    inherit stateVersion;
    inherit (target)
      system
      boot
      layout
      account
      ;
    template = lib.generators.toPretty { } (
      target.defaults
      // {
        inherit stateVersion;
        device = "@device@";
      }
    );
  }) config.installTargets;
}
