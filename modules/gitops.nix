{ self, ... }:
{
  flake.nixosModules.gitops =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.gitops;
      inherit (lib) mkOption types;
      fingerprints = types.listOf (types.strMatching "[0-9A-F]{40}");
      policy = pkgs.writeText "gitops-policy.json" (builtins.toJSON cfg);
      sshClock = pkgs.writeShellScript "gitops-ssh-clock" ''
        exec ${pkgs.python3}/bin/python3 -I ${../scripts/gitops-ssh.py} "$@"
      '';
      path = lib.makeBinPath [
        pkgs.coreutils
        pkgs.gitMinimal
        pkgs.gnupg
        pkgs.gnused
        pkgs.jq
        pkgs.util-linux
        pkgs.xxd
        config.nix.package
        config.systemd.package
      ];
      command = pkgs.writeShellScriptBin "gitops" ''
        exec ${pkgs.coreutils}/bin/env -i PATH=${path} HOME=/var/lib/gitops \
          GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 GIT_CONFIG_GLOBAL=/dev/null \
          ${lib.getExe pkgs.bash} ${../scripts/gitops.sh} ${sshClock} \
          ${../scripts/gitops-json.jq} ${policy} "$0" "$@"
      '';
      service = args: {
        restartIfChanged = false;
        unitConfig.X-StopOnRemoval = false;
        serviceConfig = {
          Type = "oneshot";
          StateDirectory = "gitops";
          StateDirectoryMode = "0700";
          UMask = "0077";
          ExecStart = "${command}/bin/gitops ${args}";
          ExecStopPost = "-${config.systemd.package}/bin/systemctl --no-block start gitops-status-local.service";
        };
      };
      pull =
        args:
        service args
        // {
          wants = [ "network-online.target" ];
          after = [ "network-online.target" ];
        };
    in
    {
      imports = [ self.nixosModules.gitops-status ];

      options.gitops = {
        enable = lib.mkEnableOption "verified NixOS deployments";
        repository = mkOption {
          type = types.nullOr (types.strMatching "https://github\\.com/[a-zA-Z0-9_-]+/[a-zA-Z0-9_.-]+\\.git");
          default = "https://github.com/alexpado/nix.git";
          description = "Repository for approved main deployments.";
        };
        testingRepository = mkOption {
          type = types.nullOr (types.strMatching "https://github\\.com/[a-zA-Z0-9_-]+/[a-zA-Z0-9_.-]+\\.git");
          default = null;
          description = "Repository for explicit testing-branch requests; null disables them.";
        };
        target = mkOption {
          type = types.strMatching "[a-z0-9][a-z0-9-]*";
          default = config.networking.hostName;
        };
        activation = mkOption {
          type = types.enum [
            "switch"
            "boot"
          ];
          default = "switch";
        };
        schedule = mkOption {
          type = types.nullOr types.nonEmptyStr;
          default = null;
          description = "systemd OnCalendar expression; null disables unattended pulls.";
        };
        trustedSigners = mkOption {
          type = fingerprints;
          default = [ ];
        };
        approvers = mkOption {
          type = fingerprints;
          default = [ ];
        };
        directApprovers = mkOption {
          type = fingerprints;
          default = [ ];
          description = "Subset of approvers whose own signed main commits also authorize deployment.";
        };
        hardwareFiles = mkOption {
          type = types.listOf (types.strMatching "[a-zA-Z0-9_-]+\\.nix");
          default = [ "${cfg.target}.nix" ];
          description = "Required files under hardware/, supplied locally if absent from Git.";
        };
        healthUnits = mkOption {
          type = types.listOf (types.strMatching "[a-zA-Z0-9_-]+\\.service");
          default = [ "systemd-journald.service" ];
        };
        requireConfirmation = lib.mkEnableOption "test activation pending SSH reconnection";
        confirmSeconds = mkOption {
          type = types.ints.between 30 1800;
          default = 300;
        };
      };

      config = lib.mkIf cfg.enable {
        assertions = [
          {
            assertion =
              (cfg.repository != null || cfg.testingRepository != null)
              && cfg.target == config.networking.hostName
              && cfg.hardwareFiles != [ ]
              && cfg.healthUnits != [ ]
              && !config.system.autoUpgrade.enable;
            message = "GitOps requires an exclusive source, local host target, hardware and health checks.";
          }
          {
            assertion =
              (cfg.trustedSigners != [ ] || cfg.directApprovers != [ ])
              && lib.intersectLists cfg.approvers cfg.trustedSigners == [ ]
              && lib.all (key: lib.elem key cfg.approvers) cfg.directApprovers
              && (cfg.schedule == null || (cfg.repository != null && cfg.approvers != [ ]));
            message = "Enroll signing fingerprints and separate approvers; scheduled main deployments require both a main source and approval policy.";
          }
          {
            assertion = !cfg.requireConfirmation || (cfg.activation == "switch" && cfg.schedule == null);
            message = "SSH-confirmed tests require explicit switch requests.";
          }
        ];
        environment.systemPackages = [ command ];
        systemd.services = {
          "gitops@" = pull "apply main %i";
          gitops-rollback = service "restore";
          gitops-verify = service "verify-boot";
        }
        // lib.optionalAttrs (cfg.testingRepository != null) {
          "gitops-testing@" = pull "apply testing %i";
        };
        systemd.timers.gitops-verify = {
          wantedBy = [ "timers.target" ];
          timerConfig.OnBootSec = "2min";
        };
        systemd.timers.gitops = lib.mkIf (cfg.schedule != null) {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = cfg.schedule;
            Unit = "gitops@latest.service";
            Persistent = true;
          };
        };
      };
    };
}
