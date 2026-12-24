{ self, ... }:
{
  flake.nixosModules.lab-access =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      access = config.labAccess;
      cfg = config.gitops;
      privateIP = lib.types.addCheck lib.types.str (
        address:
        builtins.match "(10\\.[0-9]+|172\\.(1[6-9]|2[0-9]|3[01])|192\\.168)\\.[0-9]+\\.[0-9]+" address
        != null
        && lib.all (part: builtins.match "0|[1-9][0-9]{0,2}" part != null && lib.toInt part <= 255) (
          lib.splitString "." address
        )
      );
      key = "/etc/freya-lab/authorized_keys";
    in
    {
      imports = with self.nixosModules; [
        freya
        gitops
      ];
      options.labAccess = lib.mkOption {
        default = null;
        type = lib.types.nullOr (
          lib.types.submodule {
            options = {
              interface = lib.mkOption { type = lib.types.strMatching "[a-zA-Z0-9_.-]{1,15}"; };
              address = lib.mkOption { type = privateIP; };
              client = lib.mkOption { type = privateIP; };
            };
          }
        );
        description = "Private lab management interface, local IPv4 and client IPv4.";
      };

      config = lib.mkMerge [
        {
          assertions = [
            {
              assertion = config.networking.hostName == "freya-lab";
              message = "Lab administration is exclusive to freya-lab.";
            }
            {
              assertion =
                !cfg.enable
                || (
                  access != null && cfg.requireConfirmation && cfg.channel == "main" && cfg.activation == "switch"
                );
              message = "Lab deployments require enrolled SSH and confirmed main switches.";
            }
          ];
          users.users.freya.extraGroups = [ "systemd-journal" ];
          gitops = {
            repository = lib.mkDefault "https://github.com/freya-shiyima/nix.git";
            channel = "main";
            activation = "switch";
            requireConfirmation = true;
            hardwareFiles = [
              "freya-lab.nix"
              "freya-lab-inputs.nix"
            ];
            healthUnits = [
              "sshd.service"
              "NetworkManager.service"
              "greetd.service"
            ];
          };
        }
        (lib.mkIf (access != null) {
          networking.firewall.interfaces.${access.interface}.allowedTCPPorts = [ 22 ];
          services.openssh = {
            enable = true;
            openFirewall = false;
            listenAddresses = [
              {
                addr = access.address;
                port = 22;
              }
            ];
            authorizedKeysInHomedir = false;
            authorizedKeysFiles = lib.mkForce [ key ];
            settings = {
              AllowUsers = [ "freya@${access.client}" ];
              AuthenticationMethods = "publickey";
              PasswordAuthentication = false;
              KbdInteractiveAuthentication = false;
              PermitRootLogin = "no";
              DisableForwarding = true;
            };
          };
          systemd.services.sshd = {
            wants = [ "network-online.target" ];
            after = [ "network-online.target" ];
            serviceConfig.ExecCondition = pkgs.writeShellScript "check-lab-key" ''
              set -eu
              test "$(${pkgs.coreutils}/bin/stat -c '%u:%a' ${key})" = 0:644
              mapfile -t keys < ${key}
              [[ ''${#keys[@]} == 1 && ''${keys[0]} =~ ^ssh-ed25519\ [A-Za-z0-9+/=]+(\ .*)?$ ]]
              ${pkgs.openssh}/bin/ssh-keygen -lf ${key} >/dev/null
            '';
          };
          security.sudo.extraRules = lib.optional cfg.enable {
            users = [ "freya" ];
            runAs = "root";
            commands =
              map
                (action: {
                  command = "/run/current-system/sw/bin/gitops ${action}";
                  options = [ "NOPASSWD" ];
                })
                [
                  "request"
                  "confirm"
                  "rollback"
                ];
          };
        })
      ];
    };
}
