{
  flake.nixosModules.program-vial =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      tags = [ "desktop" ];
      hostAllowsVial = config.machine.programs.vial.enable;
      requested = user: user.enable && user.programs.vial.enable;
    in
    {
      options.machine.programs.vial.enable = (lib.mkEnableOption "support for Vial on this machine") // {
        default = tags != [ ] && lib.all (tag: builtins.elem tag config.machine.tags) tags;
      };

      options.users.users = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule (
            { config, ... }:
            {
              options.programs.vial.enable = lib.mkEnableOption "Vial for this user";
              config.packages = lib.mkIf (hostAllowsVial && requested config) [ pkgs.vial ];
            }
          )
        );
      };

      config = lib.mkIf (hostAllowsVial && lib.any requested (builtins.attrValues config.users.users)) {
        services.udev = {
          packages = [ pkgs.vial ];
          # Keep the packaged uaccess tag. The group mode supplies the ACL mask.
          extraRules = ''
            KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{serial}=="*vial:f64c2b3c*", MODE="0660"
          '';
        };
      };
    };
}
