{ self, lib, ... }:
{
  perSystem = { pkgs, ... }: {
    checks.workstation-vm = pkgs.testers.runNixOSTest {
      name = "workstation";
      node.pkgs = lib.mkForce null;
      nodes.machine = {
        imports = with self.nixosModules; [
          workstation
          alexpado
          yubikey
          lock-on-removal
          intel-turbo
        ];
        system.stateVersion = "26.11";
        virtualisation = {
          memorySize = 3072;
          qemu.options = [ "-vga none -device virtio-gpu-pci" ];
        };
        systemd.services.greetd.environment.WLR_RENDERER = "pixman";
      };
      testScript = ''
        machine.start()
        machine.wait_for_unit("graphical.target")
        machine.wait_for_unit("greetd.service")
        machine.succeed("noctalia-greeter sessions | grep Umbriel")
        machine.succeed("grep 'auth substack login' /etc/pam.d/greetd")
        machine.succeed("getent group plugdev")
        for service in ["login", "sudo"]:
            machine.succeed(f"grep 'auth sufficient .*pam_u2f.so' /etc/pam.d/{service}")
        machine.succeed("grep pam_gnome_keyring.so /etc/pam.d/login")
        machine.succeed("su - alexpado -c 'mkdir -p .config/Yubico; echo existing > .config/Yubico/u2f_keys'")
        machine.fail("su - alexpado -c enroll-auth-key")
        machine.succeed("grep -x existing /home/alexpado/.config/Yubico/u2f_keys")
        machine.succeed("sudo -l -U alexpado | grep 'NOPASSWD: .*set-intel-turbo'")
        machine.fail("systemctl is-active sshd.service sddm.service")
        machine.fail("findmnt --mountpoint /home/alexpado/Nextcloud")
      '';
    };
  };
}
