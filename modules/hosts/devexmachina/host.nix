{ self, inputs, ... }:
{
  flake.nixosConfigurations.devexmachina = inputs.nixpkgs.lib.nixosSystem {
    modules = with self.nixosModules; [
      ../../../hardware/devexmachina.nix
      workstation
      alexpado
      freya
      signing
      development
      apps
      firefox
      spicetify
      osu
      vial
      tablet
      docker
      libvirt
      yubikey
      lock-on-removal
      fido-unlock
      intel-turbo
      intel-graphics
      devexmachina-network
      devexmachina-storage
      devexmachina-utilities
      devexmachina-deployment
      devexmachina-apps
      ({ pkgs, ... }: {
        networking.hostName = "devexmachina";
        system.stateVersion = "25.05";
        boot = {
          kernelPackages = pkgs.linuxPackages_latest;
          loader.systemd-boot.enable = true;
          loader.efi.canTouchEfiVariables = true;
          tmp = {
            useTmpfs = true;
            tmpfsSize = "4G";
          };
        };
        fidoUnlock.device = "luks-5e258dd9-40db-4a0f-aeb2-39d125c4e29b";
        desktop.outputs = { };

        services.ipp-usb.enable = true;
        services.printing.drivers = [ pkgs.hplip ];
        services.avahi = {
          enable = true;
          nssmdns4 = true;
          openFirewall = true;
        };
        users.users.alexpado.packages = with pkgs; [
          godot-mono
          dotnetCorePackages.sdk_8_0
        ];
        workstationMfa.enable = true;
      })
    ];
  };
}
