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
      workstationFixture = self.nixosConfigurations.devexmachina.extendModules {
        specialArgs.devexmachinaEnrollmentFile = null;
      };
      workstation = workstationFixture.config;
      lab = labFixture.config;
      pihole = (labFixture.extendModules { modules = [ { desktop.pihole.enable = true; } ]; }).config;
      piholeSource = "${pihole.desktop.localPlugins.pihole}/pihole";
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
        && !(cfg.systemd.services ? "gitops-testing@")
        && !(cfg.systemd.services ? gitops-status-local)
        && !(cfg.systemd.services ? gitops-status-poll)
        && !(cfg.systemd.paths ? gitops-status-local)
        && !(cfg.systemd.timers ? gitops)
        && !(cfg.systemd.timers ? gitops-status-poll)
        && !lib.any (rule: builtins.elem "freya" rule.users) cfg.security.sudo.extraRules;
      enrolled =
        (workstationFixture.extendModules {
          modules = [
            {
              gitops = {
                enable = true;
                schedule = "daily";
                approvers = [ "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" ];
                directApprovers = [ "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" ];
                testingRepository = "https://github.com/freya-shiyima/nix.git";
              };
            }
          ];
        }).config;
      nativeGc =
        cfg:
        cfg.nix.gc.automatic
        && cfg.nix.gc.options == "--delete-older-than 7d"
        && lib.hasInfix "OnCalendar=weekly\nPersistent=true" cfg.systemd.units."nix-gc.timer".text
        && cfg.systemd.units ? "nix-gc.service"
        && !cfg.nix.optimise.automatic
        && !cfg.nix.settings.auto-optimise-store;
      maintenanceAliases = {
        bld = ''sudo nixos-rebuild switch --flake ".#$(hostname -s)"'';
        upd = "sudo systemctl --verbose start gitops@latest.service";
        updpkgs = "nix flake update";
        cln = "sudo systemctl start nix-gc.service";
        opt = "sudo nix-store --optimise";
      };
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

        maintenance =
          assert lib.all nativeGc [
            server
            workstation
            lab
          ];
          assert !workstation.gitops.enable && workstation.gitops.activation == "boot";
          assert !lab.gitops.enable && lab.gitops.activation == "switch" && lab.gitops.schedule == null;
          assert lib.all
            (
              cfg:
              lib.getAttrs (builtins.attrNames maintenanceAliases) cfg.programs.zsh.shellAliases
              == maintenanceAliases
            )
            [
              workstation
              lab
            ];
          assert lib.all (entry: entry.assertion) enrolled.assertions;
          assert lib.hasInfix " apply main %i" enrolled.systemd.units."gitops@.service".text;
          assert lib.hasInfix " apply testing %i" enrolled.systemd.units."gitops-testing@.service".text;
          assert lib.hasInfix "Unit=gitops@latest.service" enrolled.systemd.units."gitops.timer".text;
          assert lib.hasInfix "OnCalendar=daily\nPersistent=true" enrolled.systemd.units."gitops.timer".text;
          assert lib.hasInfix "OnBootSec=2min" enrolled.systemd.units."gitops-verify.timer".text;
          pkgs.runCommand "maintenance-policy" { } "touch $out";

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
                pkgs.jq
                pkgs.shellcheck
                pkgs.yq-go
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
               noctalia plugins lint ${lab.desktop.localPlugins.turbo}/turbo
              shell=${lab.system.build.noctalia.generatedConfig}
              noctalia theme --theme-json "$shell/palettes/custom.json" --dark > palette.json
              shellcheck ${../tests/desktop.sh}
              bash ${../tests/desktop.sh} ${settings lab} "$shell"
              touch "$out"
            '';

        gitops-status =
          assert lib.hasInfix "OnCalendar=*:0/15" enrolled.systemd.units."gitops-status-poll.timer".text;
          assert lib.hasInfix "PathChanged=/run/current-system"
            enrolled.systemd.units."gitops-status-local.path".text;
          assert lib.hasInfix "--no-block start gitops-status-local.service"
            enrolled.systemd.units."gitops@.service".text;
          assert !(workstation.desktop.localPlugins ? gitops) && !(lab.desktop.localPlugins ? gitops);
          assert enrolled.security.sudo.extraRules == workstation.security.sudo.extraRules;
          pkgs.runCommand "gitops-status"
            {
              nativeBuildInputs = [
                pkgs.jq
                pkgs.luau
                pkgs.shellcheck
                pkgs.util-linux
                pkgs.yq-go
                enrolled.system.build.noctalia
              ];
            }
            ''
              export HOME=$TMPDIR/home
              export XDG_CONFIG_HOME=$HOME/.config
              mkdir -p "$XDG_CONFIG_HOME"
              shellcheck ${../scripts/gitops-status.sh} ${../tests/gitops-status.sh}
              bash ${../tests/gitops-status.sh} ${../scripts/gitops-status.sh} \
                ${../scripts/gitops-status.jq} ${../scripts/gitops-json.jq} ${../scripts/gitops-comparison.jq}
              check_entry() {
                {
                  echo 'local snapshot = (function()'
                  cat ${./features/gitops-widget}/snapshot.luau
                  echo 'end)()'
                  echo 'local function require(path) assert(path == "./snapshot.luau"); return snapshot end'
                  cat "$1" "$2"
                } > check.luau
                luau check.luau
              }
              check_entry ${./features/gitops-widget/widget.luau} ${../tests/gitops-widget.luau}
              check_entry ${./features/gitops-widget/panel.luau} ${../tests/gitops-panel.luau}
              noctalia config validate
              settings=$(yq -p toml -o json '.' ${enrolled.system.build.noctalia.generatedConfig}/settings.toml)
              jq -e '
                . as $settings
                | .widget.network.vpn_status == "both"
                  and all("turbo", "gitops"; . as $name
                    | ($settings.plugins.enabled | index("alexpado/" + $name) != null)
                      and $settings.widget[$name].type == "alexpado/\($name):\($name)"
                      and ($settings.bar.default.start | index($name) != null))
              ' <<< "$settings"
              source=$(jq -er 'first(.plugins.source[] | select(.name == "system")) | .location' <<< "$settings")
              for name in turbo gitops; do
                test -f "$source/$name/plugin.toml"
              done
              noctalia plugins lint ${enrolled.desktop.localPlugins.gitops}/gitops
              touch "$out"
            '';

        pihole-widget =
          assert !(workstation.desktop.localPlugins ? pihole) && !(lab.desktop.localPlugins ? pihole);
          assert !((server.desktop.localPlugins or { }) ? pihole);
          pkgs.runCommand "pihole-widget"
            {
              nativeBuildInputs = [
                pkgs.jq
                pkgs.luau
                pkgs.yq-go
                pihole.system.build.noctalia
              ];
            }
            ''
              export HOME=$TMPDIR/home
              export XDG_CONFIG_HOME=$HOME/.config
              mkdir -p "$XDG_CONFIG_HOME"

              noctalia config validate
              noctalia plugins lint ${piholeSource}
              yq -p toml -o json '.' ${pihole.system.build.noctalia.generatedConfig}/settings.toml |
                jq -e '(.bar.default.start | index("pihole") != null)
                       and (.plugins.enabled | index("alexpado/pihole") != null)
                       and .widget.pihole.type == "alexpado/pihole:pihole"'

              wrap() {
                echo "local function $1()"
                cat "$2"
                echo 'end'
              }
              {
                wrap protocol ${./features/pihole-widget/protocol.luau}
                wrap resolver ${./features/pihole-widget/resolver.luau}
                wrap view ${./features/pihole-widget/view.luau}
                cat <<'LUA'
              local modules = { ["./protocol.luau"] = protocol, ["./resolver.luau"] = resolver, ["./view.luau"] = view }
              local function require(path) return assert(modules[path], path)() end
              LUA
              } > modules.luau
              { cat modules.luau; echo 'local protocol, resolver = protocol(), resolver()'; cat ${../tests/pihole-data.luau}; } > data.luau
              { cat modules.luau; wrap loadService ${./features/pihole-widget/service.luau}; cat ${../tests/pihole-service.luau}; } > service.luau
              {
                cat modules.luau
                wrap loadWidget ${./features/pihole-widget/widget.luau}
                wrap loadPanel ${./features/pihole-widget/panel.luau}
                cat ${../tests/pihole-ui.luau}
              } > ui.luau
              luau data.luau service.luau ui.luau
              ${piholeSource}/pihole-helper dns | jq -e '.error == "missing-addresses"'
              ${piholeSource}/pihole-helper dns not-an-ip | jq -e '.error == "invalid-addresses"'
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
          cat ${lab.desktop.localPlugins.turbo}/turbo/widget.luau ${../tests/turbo.luau} > check.luau
          luau check.luau
          touch "$out"
        '';
      };
    };
}
