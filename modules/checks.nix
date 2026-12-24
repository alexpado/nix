{
  self,
  inputs,
  lib,
  ...
}:
{
  perSystem =
    {
      pkgs,
      labFixture,
      system,
      ...
    }:
    let
      server = self.nixosConfigurations.server-test.config;
      workstation = self.nixosConfigurations.devexmachina.config;
      lab = labFixture;
      encrypted =
        (inputs.nixpkgs.lib.nixosSystem {
          modules = [
            inputs.disko.nixosModules.disko
            (import ../disks/uefi-luks-btrfs.nix { device = "/dev/disk/by-id/virtio-fixture-only"; })
            {
              nixpkgs.hostPlatform = system;
              system.stateVersion = "26.11";
            }
          ];
        }).config;
      isolated =
        cfg:
        cfg.networking.firewall.trustedInterfaces == [ "lo" ]
        && !(cfg.networking.hosts ? "10.0.2.2")
        && !(cfg.security.wrappers ? docker-rootlesskit)
        && !(cfg.fileSystems ? "/home/alexpado/Nextcloud")
        && !(cfg.boot.initrd.luks.devices ? ${workstation.fidoUnlock.device})
        && !lib.any (
          entry: entry ? user.signingKey || entry.commit.gpgSign or false
        ) cfg.programs.git.config
        && !(cfg.virtualisation.docker.rootless.daemon.settings ? host-gateway-ip)
        && !lib.hasInfix "DISABLE_HOST_LOOPBACK=false" (
          builtins.toJSON (cfg.systemd.user.services.docker.serviceConfig.Environment or [ ])
        );
      settings = cfg: cfg.environment.etc."xdg/umbriel/config.toml".source;
      rejectedDisk =
        device:
        lib.all (layout: !(builtins.tryEval (import layout { inherit device; })).success) [
          ../disks/uefi-luks-btrfs.nix
          ../disks/uefi-btrfs.nix
        ];
      noDeployment =
        cfg:
        !(cfg.systemd.services ? "gitops@")
        && !(cfg.systemd.timers ? gitops)
        && !lib.any (rule: builtins.elem "freya" rule.users) cfg.security.sudo.extraRules;
    in
    {
      checks = {
        bootstrap =
          pkgs.runCommand "bootstrap"
            {
              nativeBuildInputs = [
                pkgs.gitMinimal
                pkgs.jq
                pkgs.nix
                pkgs.shellcheck
              ];
              targets = builtins.toJSON self.lib.installTargets;
              passAsFile = [ "targets" ];
            }
            ''
              shellcheck ${../scripts/bootstrap.sh} ${../tests/bootstrap.sh}
              bash ${../tests/bootstrap.sh} ${../scripts/bootstrap.sh} "$targetsPath"
              touch "$out"
            '';

        separation =
          assert isolated server && isolated lab;
          assert lib.all noDeployment [
            server
            workstation
            lab
          ];
          assert !(server.users.users ? freya) && !workstation.services.openssh.enable;
          assert
            lab.users.users.freya.isNormalUser && !builtins.elem "wheel" lab.users.users.freya.extraGroups;
          assert !lab.services.openssh.enable && !lab.services.displayManager.autoLogin.enable;
          assert lab.networking.hostName == "freya-lab" && !lab.gitops.enable;
          assert lab.services.upower.enable && workstation.services.upower.enable;
          assert !server.services.upower.enable;
          assert !server.services.displayManager.enable && !server.programs.umbriel.enable;
          assert !server.services.greetd.enable && !server.security.pam.services.login.u2f.enable;
          assert !server.security.pam.services.sudo.u2f.enable && !(server.system.build ? noctalia);
          assert !(server.environment.etc ? "xdg/umbriel/config.toml");
          assert !server.virtualisation.docker.rootless.enable && !(server.users.users ? alexpado);
          assert server.services.openssh.enable && !server.services.openssh.settings.PasswordAuthentication;
          assert lab.services.greetd.enable && lab.programs.umbriel.enable;
          assert lab.security.pam.services.login.u2f.enable && lab.security.pam.services.sudo.u2f.enable;
          assert lab.fileSystems."/boot".fsType == "vfat";
          assert lib.all
            (
              mount:
              lab.fileSystems.${mount}.fsType == "btrfs" && encrypted.fileSystems.${mount}.fsType == "btrfs"
            )
            [
              "/"
              "/home"
              "/nix"
            ];
          assert lab.boot.initrd.luks.devices == { } && !(lab ? fidoUnlock);
          assert lab.disko.devices.disk.system.content.partitions.system.content.type == "btrfs";
          assert builtins.attrNames encrypted.boot.initrd.luks.devices == [ "cryptroot" ];
          assert lib.all rejectedDisk [
            ""
            "/dev/vda"
            "/dev/disk/by-id/virtio-fixture-only-part2"
          ];
          assert encrypted.disko.devices.disk.system.content.partitions.system.content.askPassword;
          assert workstation.boot.initrd.luks.devices ? ${workstation.fidoUnlock.device};
          assert workstation.system.stateVersion == "25.05" && !(workstation ? disko);
          assert lib.any (entry: entry ? user.signingKey) workstation.programs.git.config;
          assert workstation.fileSystems."/home/alexpado/Nextcloud".fsType == "btrfs";
          assert workstation.networking.hosts ? "10.0.2.2";
          pkgs.runCommand "profile-separation" { } "touch $out";

        desktop =
          pkgs.runCommand "desktop-settings"
            {
              nativeBuildInputs = [
                pkgs.umbriel
                lab.system.build.noctalia
                pkgs.python3
              ];
            }
            ''
              export HOME=$TMPDIR/home
              export XDG_CONFIG_HOME=$HOME/.config
              mkdir -p "$XDG_CONFIG_HOME/umbriel"
              for config in ${settings lab} ${settings workstation}; do
                cp -f "$config" "$XDG_CONFIG_HOME/umbriel/config.toml"
                umbriel config validate
              done
              noctalia config validate
              noctalia plugins lint ${lab.desktop.turboPlugin}/turbo
              shell=${lab.system.build.noctalia.generatedConfig}
              noctalia theme --theme-json "$shell/palettes/custom.json" --dark > palette.json
              python ${../tests/desktop.py} ${settings lab} "$shell"
              touch "$out"
            '';

        turbo = pkgs.runCommand "turbo" { nativeBuildInputs = [ pkgs.luau ]; } ''
          sed "s|^file=.*|file=$TMPDIR/mock|" ${./features/turbo/set-state.sh} > helper
          if bash helper 0; then exit 1; fi
          touch mock
          for target in 1 0; do
            bash helper "$target"
            test "$(cat mock)" = "$target"
          done
          if bash helper 2 || bash helper 1 extra || bash helper; then exit 1; fi
          test "$(cat mock)" = 0
          cat ${lab.desktop.turboPlugin}/turbo/widget.luau ${../tests/turbo.luau} > check.luau
          luau check.luau
          touch "$out"
        '';
      };
    };
}
