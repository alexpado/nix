{
  flake.nixosModules.devexmachina-apps = { pkgs, ... }: {
    environment.systemPackages = with pkgs; [
      wdisplays
    ];
  };
}
