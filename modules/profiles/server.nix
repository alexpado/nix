{ self, ... }:
{
  flake.nixosModules.server = {
    imports = [ self.nixosModules.base ];
    systemd.defaultUnit = "multi-user.target";
    services.openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "no";
      };
    };
  };
}
