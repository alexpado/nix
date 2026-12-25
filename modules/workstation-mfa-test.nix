{ self, lib, ... }:
{
  perSystem =
    { pkgs, labFixture, ... }:
    let
      labWithSsh = labFixture.extendModules {
        modules = [
          {
            labAccess = lib.mkForce {
              interface = "eth1";
              address = "192.168.1.2";
              client = "192.168.1.1";
            };
          }
        ];
      };
      baseline = labWithSsh.config;
      enrolled = (labWithSsh.extendModules { modules = [ { workstationMfa.enable = true; } ]; }).config;
      workstation = (
        self.nixosConfigurations.devexmachina.extendModules {
          modules = [
            { workstationMfa.enable = lib.mkForce false; }
          ];
        }
      ).config;
      pam = cfg: cfg.security.pam.services;
      loginAuth = lib.filter (lib.hasPrefix "auth ") (lib.splitString "\n" (pam enrolled).login.text);
      servicesUnaffected = [
        "sudo"
        "sshd"
      ];
    in
    {
      checks.workstation-mfa =
        assert !baseline.workstationMfa.enable && !workstation.workstationMfa.enable;
        assert lib.all
          (
            cfg:
            lib.any (lib.hasPrefix "auth sufficient ${pkgs.pam_u2f}/lib/security/pam_u2f.so ") (
              lib.splitString "\n" (pam cfg).login.text
            )
          )
          [
            baseline
            workstation
          ];
        assert baseline.services.openssh.enable;
        assert lib.all (
          service: (pam baseline).${service}.text == (pam enrolled).${service}.text
        ) servicesUnaffected;
        assert baseline.services.openssh.settings == enrolled.services.openssh.settings;
        assert baseline.security.sudo.extraRules == enrolled.security.sudo.extraRules;
        assert baseline.boot.initrd.luks.devices == enrolled.boot.initrd.luks.devices;
        assert !enrolled.security.pam.services.login.allowNullPassword;
        assert lib.hasInfix "auth substack login" (pam enrolled).greetd.text;
        assert lib.hasInfix "pam_gnome_keyring.so auto_start" (pam enrolled).login.text;
        assert
          enrolled.services.displayManager.noctalia-greeter.settings.auth == {
            allow_empty_password = false;
            request_timeout = 90;
          };
        assert lib.all (assertion: assertion.assertion) enrolled.assertions;
        assert builtins.length loginAuth == 4;
        assert lib.all (matches: matches) (
          lib.zipListsWith lib.hasPrefix [
            "auth requisite ${enrolled.security.pam.pam_unixModulePath} #"
            "auth optional ${pkgs.gnome-keyring}/lib/security/pam_gnome_keyring.so "
            "auth [success=done default=ignore] ${pkgs.pam_u2f}/lib/security/pam_u2f.so "
            "auth [success=ok default=die] ${pkgs.google-authenticator}/lib/security/pam_google_authenticator.so "
          ] loginAuth
        );
        pkgs.runCommandCC "workstation-mfa"
          {
            nativeBuildInputs = [ pkgs.python3 ];
            buildInputs = [ pkgs.pam ];
            login = (pam enrolled).login.text;
            greetd = (pam enrolled).greetd.text;
            passAsFile = [
              "login"
              "greetd"
            ];
          }
          ''
            cc -Wall -Wextra -Werror -fPIC -shared ${../tests/workstation-mfa-pam.c} -lpam -o pam-test.so
            python ${../tests/workstation-mfa.py} "$loginPath" "$greetdPath" ${pkgs.pam}/lib/libpam.so
            touch "$out"
          '';
    };
}
