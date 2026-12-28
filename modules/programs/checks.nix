{ self, lib, ... }:
{
  perSystem =
    { pkgs, labFixture, ... }:
    let
      server = self.nixosConfigurations.server-test;
      names = map (package: package.pname or package.name);
      has = package: packages: builtins.elem package (names packages);
      vialPackages =
        cfg:
        builtins.filter (package: (package.pname or package.name) == "Vial") cfg.services.udev.packages;
      vialRule = ''KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{serial}=="*vial:f64c2b3c*", MODE="0660"'';
      withoutVialIntegration =
        cfg: vialPackages cfg == [ ] && !(lib.hasInfix "vial:f64c2b3c" cfg.services.udev.extraRules);
      machine =
        module:
        (server.extendModules {
          modules = [ module ];
        }).config;
      combination =
        host: user:
        machine {
          machine.programs = {
            ffmpeg.enable = host;
            vial.enable = host;
          };
          users.users.requester = {
            isNormalUser = true;
            programs = {
              ffmpeg.enable = user;
              vial.enable = user;
            };
          };
        };
      truthTable =
        lib.concatMap
          (
            host:
            map (user: { inherit host user; }) [
              false
              true
            ]
          )
          [
            false
            true
          ];
      multiple = machine {
        machine.tags = [
          "desktop"
          "developer"
          "gaming"
          "desktop"
          "media"
        ];
        machine.programs.ffmpeg.enable = false;
        users.users = {
          artist = {
            isNormalUser = true;
            programs = {
              ffmpeg.enable = true;
              moonlight.enable = true;
              vial.enable = true;
            };
          };
          maintainer = {
            isSystemUser = true;
            group = "nogroup";
            programs = {
              gh.enable = true;
              vial.enable = true;
            };
          };
          dormant = {
            enable = false;
            isNormalUser = true;
            programs = {
              gh.enable = true;
              vial.enable = true;
            };
          };
        };
      };
      dormantOnly = machine {
        machine.tags = [ "desktop" ];
        users.users.dormant = {
          enable = false;
          isNormalUser = true;
          programs.vial.enable = true;
        };
      };
      portable = machine {
        imports = [ self.nixosModules.alexpado ];
      };
      invalidTag = machine { machine.tags = [ "deskotp" ]; };
      labWithoutTags =
        (labFixture.extendModules { modules = [ { machine.tags = lib.mkForce [ ]; } ]; }).config;
      optionalDesktop = [
        "Vial"
        "appflowy"
        "bitwarden-desktop"
        "firefox"
        "moonlight-qt"
        "spotify"
      ];
      tagged =
        tags:
        machine {
          machine.tags = tags;

          users.users.requester = {
            isNormalUser = true;
            programs = {
              moonlight.enable = true;
              ffmpeg.enable = true;
            };
          };
        };
    in
    {
      checks.program-capabilities =
        assert lib.all (
          { host, user }:
          let
            cfg = combination host user;
            both = host && user;
            selected = cfg.users.users.requester.packages;
          in
          has "ffmpeg" selected == both
          && has "Vial" selected == both
          && withoutVialIntegration cfg == !both
          && !(has "Vial" cfg.environment.systemPackages)
          && cfg.services.openssh.enable
          && cfg.services.nginx.enable
        ) truthTable;
        assert
          lib.sort builtins.lessThan (names multiple.users.users.artist.packages) == [
            "Vial"
            "moonlight-qt"
          ];
        assert
          lib.sort builtins.lessThan (names multiple.users.users.maintainer.packages) == [
            "Vial"
            "gh"
          ];
        assert multiple.users.users.dormant.packages == [ ];
        assert dormantOnly.users.users.dormant.packages == [ ] && withoutVialIntegration dormantOnly;
        assert builtins.length (vialPackages multiple) == 1;
        assert lib.hasInfix vialRule multiple.services.udev.extraRules;
        assert !(multiple.users.groups ? plugdev);
        assert !multiple.machine.programs.ffmpeg.enable;
        assert
          multiple.machine.programs.appflowy.enable && !(has "appflowy" multiple.environment.systemPackages);
        assert !(builtins.tryEval (builtins.deepSeq invalidTag.machine.tags true)).success;
        assert portable.users.users.alexpado.programs.vial.enable;
        assert portable.users.users.alexpado.packages == [ ] && withoutVialIntegration portable;
        assert lib.all (package: !(has package portable.environment.systemPackages)) optionalDesktop;
        assert
          portable.services.openssh.enable
          && portable.services.nginx.enable
          && !portable.services.greetd.enable;
        assert labWithoutTags.services.greetd.enable && labWithoutTags.programs.umbriel.enable;
        assert labWithoutTags.users.users.alexpado.packages == [ ] && withoutVialIntegration labWithoutTags;
        # Moonlight requires both desktop and gaming.
        assert lib.all
          (
            tags:
            let
              cfg = tagged tags;
            in
            !cfg.machine.programs.moonlight.enable && !(has "moonlight-qt" cfg.users.users.requester.packages)
          )
          [
            [ ]
            [ "desktop" ]
            [ "gaming" ]
          ];

        assert has "moonlight-qt"
          (tagged [
            "desktop"
            "gaming"
          ]).users.users.requester.packages;

        # FFmpeg requires media, not desktop.
        assert !(has "ffmpeg" (tagged [ "desktop" ]).users.users.requester.packages);

        assert has "ffmpeg" (tagged [ "media" ]).users.users.requester.packages;
        pkgs.runCommand "program-capabilities" { } ''
          grep -F 'TAG+="uaccess"' ${pkgs.vial}/etc/udev/rules.d/59-vial.rules
          touch "$out"
        '';
    };
}
