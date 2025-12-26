{ config, pkgs, ... }:

{
  # Hardware & Drivers
  services = {
    pcscd.enable = true;

    udev = {
      packages = with pkgs; [ yubikey-personalization libfido2 ];

      # Lock session when disconnecting fido key
      extraRules = ''
        ACTION=="remove", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", \
          ENV{PRODUCT}=="1050/407/*", \
          RUN+="${pkgs.systemd}/bin/systemctl start lock-on-yubikey-remove.service"
      '';
    };
  };

  systemd = {
    user = {
      services.polkit-kde-authentication-agent-1 = {
        description = "polkit-kde-authentication-agent-1";
        wantedBy = [ "graphical-session.target" ];
        serviceConfig = {
          Type = "simple";
          ExecStart = "${pkgs.kdePackages.polkit-kde-agent-1}/libexec/polkit-kde-authentication-agent-1";
          Restart = "on-failure";
          RestartSec = 1;
          TimeoutStopSec = 10;
        };
      };
    };
    services.lock-on-yubikey-remove = {
      enable = true;
      description = "Lock sessions when YubiKey is removed";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.systemd}/bin/loginctl lock-sessions";
      };
    };
  };

  # USB utils and Yubikey tools
  environment.systemPackages = with pkgs; [ yubikey-manager yubikey-personalization yubioath-flutter ];

  # PAM (Login/Sudo) configuration
  security = {
    polkit.enable = true;
    pam = {
      u2f = {
        enable = true;
        settings.cue = true;
      };

      services = {
        # For the SDDM login screen (KDE start)
        sddm.u2fAuth = true;
        # For the KDE Lock Screen (Plasma 6)
        kde.u2fAuth = true;
        # For sudo commands in the terminal
        sudo.u2fAuth = true;
      };
    };
  };

  # GPG Agent settings
  programs.gnupg.agent = {
    enableExtraSocket = true;
  };

  # Required for LUKS FIDO2
  boot.initrd = {
    systemd.enable = true;
    kernelModules = [ "vfat" "nls_cp437" "nls_iso8859-1" "usbhid" ];

    # Update this on another system
    luks.devices."luks-22b7c406-94d0-49cb-bb5a-a3d8fb0f67e8" = {
      device = "/dev/disk/by-uuid/22b7c406-94d0-49cb-bb5a-a3d8fb0f67e8";
      crypttabExtraOpts = [ "fido2-device=auto" ];
    };
  };
}
