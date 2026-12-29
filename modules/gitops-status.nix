{
  flake.nixosModules.gitops-status =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      path =
        mode:
        lib.makeBinPath (
          [
            pkgs.coreutils
            pkgs.gitMinimal
            pkgs.jq
            pkgs.util-linux
            config.systemd.package
          ]
          ++ lib.optional (mode == "poll") pkgs.curl
        );
      command =
        mode:
        pkgs.writeShellScript "gitops-status-${mode}" ''
          exec ${pkgs.coreutils}/bin/env -i PATH=${path mode} HOME=/run/gitops-status \
            GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 GIT_CONFIG_GLOBAL=/dev/null \
            GIT_SSL_CAINFO=/etc/ssl/certs/ca-bundle.crt \
            ${lib.getExe pkgs.bash} ${../scripts/gitops-status.sh} ${../scripts/gitops-json.jq} \
            ${../scripts/gitops-status.jq} ${../scripts/gitops-comparison.jq} ${mode} \
            ${lib.escapeShellArg (builtins.toJSON config.gitops.repository)} \
            ${lib.escapeShellArg config.networking.hostName}
        '';
      service = mode: {
        serviceConfig = {
          Type = "oneshot";
          ExecStart = command mode;
          UMask = "0077";
          TimeoutStartSec = if mode == "poll" then "60s" else "30s";
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          ReadWritePaths = [ "/run/gitops-status" ];
        };
      };
    in
    {
      config = lib.mkIf config.gitops.enable {
        systemd.tmpfiles.rules = [ "d /run/gitops-status 0755 root root -" ];

        systemd.services.gitops-status-poll = service "poll";
        networking.networkmanager.dispatcherScripts = lib.mkIf config.networking.networkmanager.enable [
          {
            type = "basic";

            source = pkgs.writeShellScript "gitops-network-online" ''
              case "$2" in
                up)
                ;;
                connectivity-change)
                  [ "''${CONNECTIVITY_STATE:-}" = "FULL" ] || exit 0
                ;;
                *)
                  exit 0
                ;;
              esac

              ${config.systemd.package}/bin/systemctl start --no-block gitops-status-poll.service
            '';
          }
        ];
        systemd.services.gitops-status-local = service "local";
        systemd.timers.gitops-status-poll = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "30s";
            OnCalendar = "*:0/15";
            Unit = "gitops-status-poll.service";
          };
        };
        systemd.paths.gitops-status-local = {
          wantedBy = [ "multi-user.target" ];
          pathConfig.PathChanged = [
            "/var/lib/gitops/attempt.json"
            "/var/lib/gitops/deployment.json"
            "/var/lib/gitops/result.json"
            "/run/current-system"
            "/nix/var/nix/profiles/system"
          ];
        };
      };
    };
}
