{
  flake.nixosModules.yubikey = { pkgs, ... }: {
    users.groups.plugdev = { };
    services.pcscd.enable = true;
    services.udev.packages = [
      pkgs.yubikey-personalization
      pkgs.libfido2
    ];
    environment.systemPackages = with pkgs; [
      pam_u2f
      yubikey-manager
      yubikey-personalization
      yubioath-flutter
      (writeShellApplication {
        name = "enroll-auth-key";
        runtimeInputs = [
          coreutils
          pam_u2f
        ];
        text = ''
          if (( EUID == 0 )); then
            echo "Run this as the account being enrolled." >&2
            exit 1
          fi
          umask 077
          dir="''${XDG_CONFIG_HOME:-$HOME/.config}/Yubico"
          mkdir -p "$dir"
          dest="$dir/u2f_keys"
          if [[ -e "$dest" || -L "$dest" ]]; then
            echo "Enrollment already exists; refusing to replace it." >&2
            exit 1
          fi
          tmp=$(mktemp "$dir/.enrollment.XXXXXXXX")
          trap 'rm -f "$tmp"' EXIT
          pamu2fcfg -u "$(id -un)" > "$tmp"
          test -s "$tmp"
          ln -T "$tmp" "$dest"
        '';
      })
    ];

    security.pam = {
      u2f = {
        control = "sufficient";
        settings.cue = true;
      };
      # greetd includes login; Noctalia's PAM helper uses login directly.
      services.login.u2f.enable = true;
      services.sudo.u2f.enable = true;
    };
  };

  flake.nixosModules.lock-on-removal = { pkgs, ... }: {
    services.udev.extraRules = ''
      ACTION=="remove", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ENV{PRODUCT}=="1050/*", RUN+="${pkgs.systemd}/bin/loginctl lock-sessions"
    '';
  };

  flake.nixosModules.fido-unlock = { config, lib, ... }: {
    options.fidoUnlock.device = lib.mkOption {
      type = lib.types.nonEmptyStr;
      description = "Existing initrd LUKS mapper name to unlock with an enrolled token.";
    };
    config.boot.initrd = {
      kernelModules = [
        "vfat"
        "nls_cp437"
        "nls_iso8859-1"
        "usbhid"
      ];
      luks.devices.${config.fidoUnlock.device}.crypttabExtraOpts = [ "fido2-device=auto" ];
    };
  };
}
