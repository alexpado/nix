{ self, ... }:
{
  flake.nixosModules.devexmachina-deployment =
    { lib, ... }:
    let
      enrollment = ../../../hardware/devexmachina-gitops.nix;
      hasEnrollment = builtins.pathExists enrollment;
    in
    {
      imports = [
        self.nixosModules.gitops
      ]
      ++ lib.optional hasEnrollment {
        gitops = import enrollment;
      };

      gitops = {
        activation = lib.mkDefault "boot";
        hardwareFiles = [ "devexmachina.nix" ] ++ lib.optional hasEnrollment "devexmachina-gitops.nix";
      };
    };
}
