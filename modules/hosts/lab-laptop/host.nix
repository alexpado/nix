{
  self,
  inputs,
  lib,
  ...
}:
let
  hardware = ../../../hardware/lab-laptop.nix;
  selection = ../../../hardware/lab-laptop-inputs.nix;
  laptop =
    {
      device,
      stateVersion,
      outputs ? { },
      fido ? false,
    }:
    assert lib.assertMsg (
      builtins.match "[0-9]{2}\\.(05|11)" stateVersion != null
    ) "Set the laptop's initial stateVersion to the installed release (YY.MM).";
    {
      imports = [
        self.nixosModules.lab-laptop
        inputs.disko.nixosModules.disko
        (import ../../../disks/uefi-luks-btrfs.nix { inherit device; })
      ]
      ++ lib.optional fido self.nixosModules.fido-unlock;
      config = {
        system.stateVersion = stateVersion;
        desktop.outputs = outputs;
      }
      // lib.optionalAttrs fido { fidoUnlock.device = "cryptroot"; };
    };
in
{
  flake.nixosModules.lab-laptop = {
    imports = with self.nixosModules; [
      workstation
      alexpado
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
      intel-turbo
    ];
    networking.hostName = "lab-laptop";
    boot.loader.systemd-boot.enable = true;
    boot.loader.efi.canTouchEfiVariables = true;
    services.power-profiles-daemon.enable = true;
  };

  flake.nixosConfigurations =
    lib.optionalAttrs (builtins.pathExists hardware && builtins.pathExists selection)
      {
        lab-laptop = inputs.nixpkgs.lib.nixosSystem {
          modules = [
            hardware
            (laptop (import selection))
            self.nixosModules.signing
          ];
        };
      };

  perSystem =
    { system, ... }:
    let
      fixture = inputs.nixpkgs.lib.nixosSystem {
        modules = [
          { nixpkgs.hostPlatform = system; }
          (laptop {
            device = "/dev/disk/by-id/virtio-fixture-only";
            stateVersion = "26.11";
            outputs = {
              panel = "test-panel";
              main = "test-main";
              secondary = "test-secondary";
            };
          })
        ];
      };
    in
    {
      checks.laptop-fixture = fixture.config.system.build.toplevel;
      _module.args.laptopFixture = fixture.config;
    };
}
