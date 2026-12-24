{ inputs, self, ... }:
{
  flake.nixosModules.server-test = { pkgs, ... }: {
    imports = [ self.nixosModules.server ];
    networking.hostName = "server-test";
    system.stateVersion = "26.11";
    users.users.admin = {
      isNormalUser = true;
      extraGroups = [ "wheel" ];
    };
    services.nginx = {
      enable = true;
      virtualHosts.localhost.root = pkgs.writeTextDir "index.html" "server-test ready";
    };
    networking.firewall.allowedTCPPorts = [ 80 ];
  };

  flake.nixosConfigurations.server-test = inputs.nixpkgs.lib.nixosSystem {
    modules = [
      self.nixosModules.server-test
      ({ modulesPath, ... }: {
        imports = [ (modulesPath + "/virtualisation/qemu-vm.nix") ];
        nixpkgs.hostPlatform = "x86_64-linux";
        virtualisation.graphics = false;
        services.getty.autologinUser = "admin";
        security.sudo.wheelNeedsPassword = false;
      })
    ];
  };

  perSystem = { pkgs, ... }: {
    checks.server-vm = pkgs.testers.runNixOSTest {
      name = "server-test";
      nodes.machine = self.nixosModules.server-test;
      testScript = ''
        machine.start(allow_reboot=True)
        machine.wait_for_unit("multi-user.target")
        machine.wait_for_unit("sshd.service")
        machine.wait_for_unit("nginx.service")
        machine.succeed("curl -fsS localhost | grep 'server-test ready'")
        machine.succeed("install -d -m700 -o admin /home/admin/.ssh")
        machine.succeed('ssh-keygen -q -t ed25519 -N "" -f /run/client')
        machine.succeed("install -m600 -o admin /run/client.pub /home/admin/.ssh/authorized_keys")
        machine.succeed("ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -i /run/client admin@localhost id -nG | grep -w wheel")
        machine.fail("systemctl is-active graphical.target display-manager.service docker.service")
        machine.fail("getent passwd alexpado")
        machine.fail("grep -E 'host.docker.internal|devexmachina' /etc/hosts")
        machine.fail("grep -r pam_u2f /etc/pam.d")
        machine.reboot()
        machine.wait_for_unit("nginx.service")
        machine.succeed("curl -fsS localhost | grep 'server-test ready'")
      '';
    };
  };
}
