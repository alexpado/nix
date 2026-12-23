{ self, lib, ... }:
{
  perSystem =
    { pkgs, laptopFixture, ... }:
    let
      server = self.nixosConfigurations.server-test.config;
      workstation = self.nixosConfigurations.devexmachina.config;
      laptop = laptopFixture;
      isolated =
        cfg:
        cfg.networking.firewall.trustedInterfaces == [ "lo" ]
        && !(cfg.networking.hosts ? "10.0.2.2")
        && !(cfg.security.wrappers ? docker-rootlesskit)
        && !(cfg.fileSystems ? "/home/alexpado/Nextcloud")
        && !(cfg.boot.initrd.luks.devices ? ${workstation.fidoUnlock.device})
        && !(cfg.users.users ? freya)
        && !lib.any (
          entry: entry ? user.signingKey || entry.commit.gpgSign or false
        ) cfg.programs.git.config
        && !(cfg.virtualisation.docker.rootless.daemon.settings ? host-gateway-ip)
        && !lib.hasInfix "DISABLE_HOST_LOOPBACK=false" (
          builtins.toJSON (cfg.systemd.user.services.docker.serviceConfig.Environment or [ ])
        );
      settings = cfg: cfg.environment.etc."xdg/umbriel/config.toml".source;
      rejectedDisk =
        device: !(builtins.tryEval (import ../disks/uefi-luks-btrfs.nix { inherit device; })).success;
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
          assert isolated server && isolated laptop;
          assert laptop.services.upower.enable && workstation.services.upower.enable;
          assert !server.services.upower.enable;
          assert !server.services.displayManager.enable && !server.programs.umbriel.enable;
          assert !server.services.greetd.enable && !server.security.pam.services.login.u2f.enable;
          assert !server.security.pam.services.sudo.u2f.enable && !(server.system.build ? noctalia);
          assert !(server.environment.etc ? "xdg/umbriel/config.toml");
          assert !server.virtualisation.docker.rootless.enable && !(server.users.users ? alexpado);
          assert server.services.openssh.enable && !server.services.openssh.settings.PasswordAuthentication;
          assert laptop.services.greetd.enable && laptop.programs.umbriel.enable;
          assert
            laptop.security.pam.services.login.u2f.enable && laptop.security.pam.services.sudo.u2f.enable;
          assert laptop.fileSystems."/boot".fsType == "vfat";
          assert lib.all (mount: laptop.fileSystems.${mount}.fsType == "btrfs") [
            "/"
            "/home"
            "/nix"
          ];
          assert builtins.attrNames laptop.boot.initrd.luks.devices == [ "cryptroot" ];
          assert lib.all rejectedDisk [
            ""
            "/dev/vda"
            "/dev/disk/by-id/virtio-fixture-only-part2"
          ];
          assert laptop.disko.devices.disk.system.content.partitions.system.content.askPassword;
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
                laptop.system.build.noctalia
                pkgs.python3
              ];
            }
            ''
              export HOME=$TMPDIR/home
              export XDG_CONFIG_HOME=$HOME/.config
              mkdir -p "$XDG_CONFIG_HOME/umbriel"
              for config in ${settings laptop} ${settings workstation}; do
                cp -f "$config" "$XDG_CONFIG_HOME/umbriel/config.toml"
                umbriel config validate
              done
              noctalia config validate
              noctalia plugins lint ${laptop.desktop.turboPlugin}/turbo
              shell=${laptop.system.build.noctalia.generatedConfig}
              noctalia theme --theme-json "$shell/palettes/custom.json" --dark > palette.json
              python ${../tests/desktop.py} ${settings laptop} "$shell"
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
          cat ${laptop.desktop.turboPlugin}/turbo/widget.luau ${../tests/turbo.luau} > check.luau
          luau check.luau
          touch "$out"
        '';
      };
    };
}
