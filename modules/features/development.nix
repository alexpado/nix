{
  flake.nixosModules.development = { pkgs, ... }: {
    environment.systemPackages = with pkgs; [
      android-tools
      git
      gh
      jq
      nodejs_24
      vscode
      yarn-berry
      jetbrains-toolbox
    ];
    programs.gnupg.agent = {
      enable = true;
      enableSSHSupport = true;
      enableExtraSocket = true;
      pinentryPackage = pkgs.pinentry-gnome3;
    };
  };

  flake.nixosModules.docker = {
    virtualisation.docker.rootless = {
      enable = true;
      setSocketVariable = true;
    };
  };

  flake.nixosModules.libvirt = {
    virtualisation.libvirtd.enable = true;
    virtualisation.spiceUSBRedirection.enable = true;
    programs.virt-manager.enable = true;
    users.groups.libvirtd.members = [ "alexpado" ];
  };
}
