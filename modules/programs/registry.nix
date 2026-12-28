{ self, ... }:
{
  flake.nixosModules.program-capabilities = {
    imports = with self.nixosModules; [
      machine-tags
      user-packages
      program-vial
    ];
  };
}
