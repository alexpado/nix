{ self, lib, ... }:
{
  perSystem = { pkgs, ... }: {
    checks.gitops =
      pkgs.runCommand "gitops"
        {
          nativeBuildInputs = [
            pkgs.gitMinimal
            pkgs.gnupg
            pkgs.jq
            pkgs.shellcheck
            pkgs.util-linux
            pkgs.xxd
          ];
        }
        ''
          shellcheck ${../scripts/gitops.sh} ${../tests/gitops.sh}
          bash ${../tests/gitops.sh} ${../scripts/gitops.sh} ${../scripts/gitops-json.jq}
          touch "$out"
        '';

    checks.gitops-vm = pkgs.testers.runNixOSTest {
      name = "gitops-ssh-recovery";
      nodes.client = { };
      nodes.machine =
        { config, ... }:
        let
          vmPolicy = pkgs.writeText "vm-policy.json" (builtins.toJSON config.gitops);
          sshClock = pkgs.writeShellScript "gitops-ssh-clock" ''
            exec ${pkgs.python3}/bin/python3 -I ${../scripts/gitops-ssh.py} "$@"
          '';
          vmCandidate = pkgs.writeShellScript "vm-candidate" ''
            set -euo pipefail
            umask 077
            source ${../scripts/gitops.sh}
            SSH_CLOCK=${sshClock}
            JSON_READER=${../scripts/gitops-json.jq}

            checkout() {
              jq -cn --arg revision "$4" '{branch:"testing", $revision, hardware:"fixture"}'
            }

            build() {
              local revision name
              revision=$(read_state attempt.json | jq -er '.revision')
              case "$revision" in
                aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa) name=blocked ;;
                bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb) name=healthy ;;
                *) return 1 ;;
              esac
              realpath -e "/run/booted-system/specialisation/$name"
            }

            main ${vmPolicy} /run/booted-system/sw/bin/gitops apply testing "$1"
          '';
        in
        {
          imports = with self.nixosModules; [
            lab-access
            program-capabilities
          ];
          networking.hostName = lib.mkForce "freya-lab";
          users.users.freya.packages = lib.mkForce [ ];
          labAccess = {
            interface = "eth1";
            address = "192.168.1.2";
            client = "192.168.1.1";
          };
          gitops = {
            enable = true;
            trustedSigners = [ (lib.concatStrings (lib.replicate 40 "0")) ];
            confirmSeconds = 30;
            healthUnits = lib.mkForce [ "sshd.service" ];
          };
          nix.enable = true;
          # QEMU boots the kernel directly; generate GRUB entries without writing a disk MBR.
          boot.loader.grub.device = lib.mkOverride 0 "nodev";
          virtualisation.writableStore = true;
          virtualisation.memorySize = 2048;
          specialisation.blocked.configuration.services.openssh.settings.AllowUsers = lib.mkForce [
            "nobody"
          ];
          specialisation.healthy.configuration.environment.etc."gitops-healthy".text = "healthy\n";

          # Substitute only source/build with local VM specialisations. Activation, the
          # independent timer, SSH confirmation and recovery use the production code.
          systemd.services."gitops-testing@" = {
            path = [
              config.nix.package
              pkgs.coreutils
              pkgs.jq
              pkgs.util-linux
            ];
            serviceConfig.ExecStart = lib.mkForce "${vmCandidate} %i";
          };
        };
      testScript = ''
        start_all()
        machine.wait_for_unit("multi-user.target")
        client.wait_for_unit("multi-user.target")
        machine.fail("systemctl is-active sshd")
        machine.succeed("nix-env -p /nix/var/nix/profiles/system --set $(readlink -f /run/current-system)")
        client.succeed('ssh-keygen -q -t ed25519 -N "" -f /run/client')
        public = client.succeed("cat /run/client.pub").strip()
        machine.succeed("mkdir /etc/freya-lab")
        machine.succeed(f"echo '{public}' > /etc/freya-lab/authorized_keys; chmod 644 /etc/freya-lab/authorized_keys")
        machine.succeed("systemctl start sshd")
        host = machine.succeed("cat /etc/ssh/ssh_host_ed25519_key.pub").strip()
        client.succeed(f"echo '192.168.1.2 {host}' > /run/known_hosts")
        # Never let ssh consume the test driver's command stream. Only deployment
        # requests and confirmations get stdin, from an explicit here-string.
        ssh = (
            "timeout -k 5s 60s ssh -T -S none -i /run/client -o BatchMode=yes "
            "-o ConnectTimeout=5 -o ServerAliveInterval=5 -o ServerAliveCountMax=2 "
            "-o StrictHostKeyChecking=yes -o UserKnownHostsFile=/run/known_hosts"
        )
        target = "freya@192.168.1.2"
        probe = f"{ssh} -n {target}"
        sudo = "sudo -n /run/current-system/sw/bin/gitops"
        client.wait_until_succeeds(f"{probe} id", timeout=60)
        for command in [
            f"{probe} sudo -n id",
            f"{probe} {sudo} apply main latest",
            f"{ssh} {target} {sudo} request <<< invalid",
        ]:
            status, output = client.execute(f"{command} 2>&1", timeout=70)
            assert status == 1, f"Expected refusal, got {status}: {command}: {output}"

        result = "/var/lib/gitops/result.json"
        profile = "/nix/var/nix/profiles/system"
        def result_is(status, revision):
            return (
                f"${lib.getExe pkgs.jq} -e --arg status {status} --arg revision {revision} "
                f"'.status == $status and .revision == $revision' {result}"
            )

        blocked = "a" * 40
        client.succeed(f"{ssh} {target} {sudo} request <<< {blocked}", timeout=70)
        machine.wait_until_succeeds(result_is("confirming", blocked), timeout=90)
        status, output = client.execute(f"{probe} true 2>&1", timeout=70)
        assert status == 255 and "Permission denied" in output, f"Expected SSH rejection, got {status}: {output}"
        machine.wait_until_succeeds(result_is("rolled-back", blocked), timeout=90)
        machine.succeed(f"test /run/current-system -ef /run/booted-system && test {profile} -ef /run/booted-system")
        client.succeed(f"{probe} true", timeout=70)

        good = "b" * 40
        healthy = "/run/booted-system/specialisation/healthy"
        client.succeed(f"{ssh} {target} {sudo} request <<< {good}", timeout=70)
        machine.wait_until_succeeds(result_is("confirming", good), timeout=90)
        machine.succeed(f"test /run/current-system -ef {healthy} && test {profile} -ef /run/booted-system")
        machine.succeed("grep -x healthy /etc/gitops-healthy")
        machine.fail(f"echo {good} | env SSH_CONNECTION='192.168.1.1 1234 192.168.1.2 22' gitops confirm")
        machine.fail("${lib.getExe' pkgs.util-linux "flock"} /var/lib/gitops/lock gitops restore")
        machine.succeed(result_is("confirming", good))
        client.succeed(f"{ssh} {target} {sudo} confirm <<< {good}", timeout=70)
        machine.succeed(result_is("switch", good))
        machine.succeed(f"test {profile} -ef {healthy} && test ! {profile} -ef /run/booted-system")
      '';
    };
  };
}
