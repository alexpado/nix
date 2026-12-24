{ self, ... }:
{
  flake.nixosModules.devexmachina-deployment =
    { lib, specialArgs, ... }:
    let
      enrollment = specialArgs.devexmachinaEnrollmentFile or ../../../hardware/devexmachina-gitops.nix;
      hasEnrollment = enrollment != null && builtins.pathExists enrollment;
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
