{ inputs, ... }:
{
  systems = [ "x86_64-linux" ];
  perSystem = { pkgs, system, ... }: {
    packages.disko = inputs.disko.packages.${system}.disko;
    formatter = pkgs.nixfmt-tree.override { settings.excludes = [ "apps/code-fusion/*" ]; };
  };
}
