{
  flake.nixosModules.workstation-mfa =
    {
      config,
      lib,
      pkgs,
      utils,
      ...
    }:
    let
      cfg = config.workstationMfa;
      state = "/var/lib/workstation-mfa";
    in
    {
      options.workstationMfa.enable = lib.mkEnableOption "experimental workstation login MFA";

      config = lib.mkMerge [
        {
          environment.systemPackages = [
            (pkgs.writeShellApplication {
              name = "enroll-mfa";

              runtimeInputs = with pkgs; [
                coreutils
                diffutils
                gawk
                google-authenticator
              ];

              text = builtins.readFile ../scripts/enroll-mfa.sh;
            })
          ];
        }

        (lib.mkIf cfg.enable {
          environment.systemPackages = [ pkgs.google-authenticator ];

          systemd.tmpfiles.rules = [
            "d ${state} 0755 root root -"
            "d ${state}/totp 0700 root root -"
          ];

          security.pam.services.login = {
            allowNullPassword = lib.mkForce false;
            enableGnomeKeyring = true;

            # Replace only auth: the usual stack can return early on a password
            # or a FIDO key. Keep its account, password and session rules.
            rules.auth = lib.mkForce (
              utils.pam.autoOrderRules [
                {
                  name = "unix";
                  control = "requisite";
                  modulePath = config.security.pam.pam_unixModulePath;
                }
                {
                  name = "gnome_keyring";
                  control = "optional";
                  modulePath = "${pkgs.gnome-keyring}/lib/security/pam_gnome_keyring.so";
                }
                {
                  name = "u2f";
                  control = "[success=done default=ignore]";
                  modulePath = "${pkgs.pam_u2f}/lib/security/pam_u2f.so";
                  settings = {
                    authfile = "${state}/u2f_keys";
                    cue = true;
                  };
                }
                {
                  name = "google_authenticator";
                  control = "[success=ok default=die]";
                  modulePath = "${pkgs.google-authenticator}/lib/security/pam_google_authenticator.so";
                  settings = {
                    secret = "${state}/totp/\${USER}";
                    user = "root";
                    no_increment_hotp = true;
                    noskewadj = true;
                  };
                }
              ]
            );
          };

          services.displayManager.noctalia-greeter.settings.auth =
            lib.mkIf config.services.displayManager.noctalia-greeter.enable
              {
                allow_empty_password = false;
                request_timeout = 90;
              };
        })
      ];
    };
}
