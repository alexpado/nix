{
  self,
  inputs,
  lib,
  ...
}:
let
  name = "freya-lab";
  layout = "uefi-btrfs";
  hardware = ../../../hardware + "/${name}.nix";
  selection = ../../../hardware + "/${name}-inputs.nix";
  defaults.outputs = { };
  lab =
    {
      device,
      stateVersion,
      outputs ? defaults.outputs,
      access ? null,
      deployment ? { },
      mfa ? false,
    }:
    assert lib.assertMsg (
      builtins.match "[0-9]{2}\\.(05|11)" stateVersion != null
    ) "Set the lab's initial stateVersion to the installed release (YY.MM).";
    {
      imports = [
        self.nixosModules.${name}
        inputs.disko.nixosModules.disko
        (import (../../../disks + "/${layout}.nix") { inherit device; })
      ];
      config = {
        system.stateVersion = stateVersion;
        desktop.outputs = outputs;
        labAccess = access;
        gitops = deployment;
        workstationMfa.enable = lib.mkDefault mfa;
      };
    };
in
{
  installTargets.${name} = {
    inherit layout defaults;
    system = "x86_64-linux";
    boot = "uefi";
    account = "alexpado";
  };

  flake.nixosModules.${name} = {
    imports = with self.nixosModules; [
      workstation
      alexpado
      lab-access
      development
      firefox
      spicetify
      osu
      tablet
      docker
      libvirt
      yubikey
      lock-on-removal
      intel-turbo
    ];
    machine.tags = [
      "desktop"
      "developer"
      "gaming"
    ];
    networking.hostName = name;
    boot.loader.systemd-boot.enable = true;
    boot.loader.efi.canTouchEfiVariables = true;
    services.power-profiles-daemon.enable = true;
  };

  flake.nixosConfigurations =
    lib.optionalAttrs (builtins.pathExists hardware && builtins.pathExists selection)
      {
        ${name} = inputs.nixpkgs.lib.nixosSystem {
          modules = [
            hardware
            (lab (import selection))
          ];
        };
      };

  perSystem =
    { system, ... }:
    let
      fixture = inputs.nixpkgs.lib.nixosSystem {
        modules = [
          { nixpkgs.hostPlatform = system; }
          (lab {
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
      checks.freya-lab-fixture = fixture.config.system.build.toplevel;
      _module.args.labFixture = fixture;
    };
}
