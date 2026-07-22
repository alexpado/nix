{ config, lib, pkgs, ...}:

with lib;

let
  cfg = config.preferences;

  enroll-fido-key = pkgs.writeShellScriptBin "enroll-fido-key" ''
    set -e
    clear
    echo "============================================================="
    echo "                  YUBIKEY ENROLLMENT SCRIPT                  "
    echo "============================================================="
    echo
    echo "This wizard will help you configure your YubiKey to secure"
    echo "access to your computer."
    echo
    echo "Before continuing with key enrollment, please make sure your"
    echo "FIDO2 / YubiKey is plugged in. When the key begins flashing,"
    echo "touch the metal sensor to register."
    echo
    read -r -n 1 -s -p "Press any key to continue..."
    echo
    echo
    echo " > Enrolling your key for login and administrative tasks..."
    mkdir -p "$HOME/.config/Yubico"
    chmod 700 "$HOME/.config/Yubico"
    
    # Run pamu2fcfg with explicit user mapping (-u) as requested
    if ${pkgs.pam_u2f}/bin/pamu2fcfg -u "$USER" > "$HOME/.config/Yubico/u2f_keys"; then
      chmod 600 "$HOME/.config/Yubico/u2f_keys"
      echo "   » PAM Enrollment Success"
    else
      echo "   » PAM Enrollment Failure. Please try again later."
      exit 1
    fi

    echo
    ${if cfg.yubikey.luks-disk-uuid != null then ''
      echo "============================================================="
      echo "                  LUKS ENROLLMENT STEP                       "
      echo "============================================================="
      echo
      echo "A LUKS disk UUID (${cfg.yubikey.luks-disk-uuid}) was detected in your"
      echo "NixOS config. This step requires root privileges and your"
      echo "current LUKS passphrase."
      echo
      read -r -n 1 -p "Do you want to enroll this YubiKey for full-disk decryption? (y/N) " reply
      echo
      if [[ "$reply" =~ ^[Yy]$ ]]; then
        echo " > Enrolling FIDO2 key to LUKS device..."
        if sudo ${pkgs.systemd}/bin/systemd-cryptenroll --fido2-device=auto /dev/disk/by-uuid/${cfg.yubikey.luks-disk-uuid}; then
          echo "   » LUKS Enrollment Success"
        else
          echo "   » LUKS Enrollment Failure"
        fi
      else
        echo " > LUKS enrollment skipped by user."
      fi
    '' else ''
      echo "No LUKS partition UUID configured in your NixOS settings. Skipping LUKS step."
    ''}

    echo
    echo "============================================================="
    echo "                  ENROLLMENT COMPLETE                        "
    echo "============================================================="
  '';

  headline-theme = pkgs.fetchFromGitHub {
    owner = "Moarram";
    repo = "headline";
    rev = "5bd5027559df7b584496baae7bc3a19f20294baf";
    sha256 = "sha256-1x3kiQg/uxzv8t0RIYIBUsqSHdzodElZ5U7UfUM6g+w=";
  };

  fzf-tab-plugin = pkgs.fetchFromGitHub {
    owner = "Aloxaf";
    repo = "fzf-tab";
    rev = "2abe1f2f1cbcb3d3c6b879d849d683de5688111f";
    sha256 = "sha256-zc9Sc1WQIbJ132hw73oiS1ExvxCRHagi6vMkCLd4ZhI=";
  };

  zsh-custom-dir = pkgs.stdenv.mkDerivation {
    name = "zsh-custom";
    phases = [ "installPhase" ];
    installPhase = ''
      mkdir -p $out/themes
      mkdir -p $out/plugins/fzf-tab

      cp ${headline-theme}/headline.zsh-theme $out/themes/headline.zsh-theme
      cp -r ${fzf-tab-plugin}/* $out/plugins/fzf-tab/
    '';
  };
in
{
  options.preferences = {
    name = mkOption {
      type        = types.str;
      description = "Name of the computer.";
    };

    tmpfs = mkEnableOption "Use RAM for temporary storage. Recommended for SSDs";

    developer = {
      name = mkOption {
        type        = types.str;
        description = "The full name of the developer.";
      };

      email = mkOption {
        type        = types.str;
        description = "The git mail address of the developer.";
      };

      keyid = mkOption {
        type        = types.str;
        description = "The [SC] key ID for git commit signing.";
      };
    };

    yubikey = {
      enable              = mkEnableOption "Support for Yubikey Authentication";
      lock-when-unplugged = mkEnableOption "Whether to lock the user session when the Yubikey is unplugged.";
      luks-disk-uuid      = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "The UUID of the LUKS partition to unlock using FIDO2";
      };
    };

    docker = {
      enable        = mkEnableOption "Enable rootless docker.";
      loopback-hack = mkEnableOption "Use loopback hack when container may use both internal & external network access.";
    };

    virtualisation = {
      enable        = mkEnableOption "Enable virt-manager";
      allowed-users = mkOption {
        type        = types.listOf types.str;
        description = "List of username allowed to use virtualisation.";
      };
    };
  };

  config = mkMerge [
    # GLOBALS
    {
      boot = {
        kernelPackages = pkgs.linuxPackages_latest;

        loader = {
          systemd-boot.enable      = true;
          efi.canTouchEfiVariables = true;
        };

        tmp = mkIf cfg.tmpfs {
          useTmpfs = true;
          tmpfsSize = "4G";
        };
      };

      networking = {
        hostName = cfg.name;
        networkmanager.enable = true;
      };

      services = {
        pipewire = {
          enable            = true;
          alsa.enable       = true;
          alsa.support32Bit = true;
          pulse.enable      = true;
        };

        xserver.enable                = true;
        printing.enable               = true;
        displayManager.sddm.enable    = true;
        desktopManager.plasma6.enable = true;
      };

      security.rtkit.enable = true;

      environment = {
        sessionVariables.NIXOS_OZONE_WL = "1";

        systemPackages = with pkgs; [
          alsa-utils
          appimage-run
          btop
          fastfetch
          gparted
          wget
          wl-clipboard
          zenity
        ];
      };
    }

    # ZSH
    {
      users.defaultUserShell     = pkgs.zsh;
      environment.shells         = with pkgs; [ zsh ];

      programs.zsh = {
        enable                    = true;
        enableCompletion          = true;
        autosuggestions.enable    = true;
        syntaxHighlighting.enable = true;
        
        shellAliases = {
          cln = "sudo nix-collect-garbage -d && sudo nix-store --gc && sudo nix-store --optimise && sudo nixos-rebuild boot";
          upd = "sudo nixos-rebuild switch && sudo nix-channel --update && sudo nixos-rebuild switch --upgrade";
          bld = "sudo nixos-rebuild switch";
        };

        ohMyZsh = {
          enable  = true;
          plugins = [ "git" "fzf-tab" "gpg-agent"];
          theme   = "headline";
          custom  = "${zsh-custom-dir}";
        };

        interactiveShellInit = ''
          # disable sort when completing `git checkout`
          zstyle ':completion:*:git-checkout:*' sort false
          # set descriptions format to enable group support
          zstyle ':completion:*:descriptions' format '[%d]'
          # preview directory's content with eza or ls when completing cd
          zstyle ':fzf-tab:complete:cd:*' fzf-preview 'ls -al $realpath'
        '';
      };
    }

    # DEV
    {
      environment.systemPackages = with pkgs; [ 
        android-tools
        git
        jq
        nodejs_24
        vscode
        yarn-berry 
        jetbrains-toolbox
      ];

      programs.gnupg.agent = {
        enable            = true;
        enableSSHSupport  = true;
        enableExtraSocket = true;
      };

      programs.git = {
        enable = true;
        config = {
          user = {
            name       = cfg.developer.name;
            email      = cfg.developer.email;
            signingKey = cfg.developer.keyid;
          };
          commit.gpgSign = true;
          tag.gpgSign    = true;
          gpg.program    = "${pkgs.gnupg}/bin/gpg2";
        };
      };

      nixpkgs.config.allowUnfree = true;
    }

    # LOCALE
    {
      time.timeZone = "Europe/Paris";

      i18n = {
        defaultLocale = "en_US.UTF-8";

        extraLocaleSettings = {
          LC_ADDRESS        = "fr_FR.UTF-8";
          LC_IDENTIFICATION = "fr_FR.UTF-8";
          LC_MEASUREMENT    = "fr_FR.UTF-8";
          LC_MONETARY       = "fr_FR.UTF-8";
          LC_NAME           = "fr_FR.UTF-8";
          LC_NUMERIC        = "fr_FR.UTF-8";
          LC_PAPER          = "fr_FR.UTF-8";
          LC_TELEPHONE      = "fr_FR.UTF-8";
          LC_TIME           = "fr_FR.UTF-8";
        };
      };

      console.keyMap = "us-acentos";

      services.xserver.xkb = {
        layout  = "us";
        variant = "intl";
      };
    }

    # FONTS
    {
      fonts = {
        fontDir.enable = true;

        fontconfig = {
          defaultFonts = {
            emoji     = [ "OpenMoji Color" ];
            monospace = [ "FreeMono" ];
            sansSerif = [ "FreeSans" ];
            serif     = [ "FreeSerif" ];
          };
          enable = true;
        };

        packages = with pkgs; [
          freefont_ttf
          nerd-fonts.fira-code
          nerd-fonts.jetbrains-mono
          openmoji-color
        ];
      };
    }

    # FIDO AUTH
    (mkIf cfg.yubikey.enable {
      services = {
        pcscd.enable = true;

        udev = {
          packages = with pkgs; [ yubikey-personalization libfido2 ];

          extraRules = lib.mkIf cfg.yubikey.lock-when-unplugged ''
            ACTION=="remove",\
              ENV{ID_BUS}=="usb",\
              ENV{ID_MODEL_ID}=="0407",\
              ENV{ID_VENDOR_ID}=="1050",\
              RUN+="${pkgs.systemd}/bin/loginctl lock-sessions"
          '';
        };
      };

      systemd = {
        user.services.polkit-kde-authentication-agent-1 = {
          description   = "polkit-kde-authentication-agent-1";
          wantedBy      = [ "graphical-session.target" ];
          serviceConfig = {
            Type           = "simple";
            ExecStart      = "${pkgs.kdePackages.polkit-kde-agent-1}/libexec/polkit-kde-authentication-agent-1";
            Restart        = "on-failure";
            RestartSec     = 1;
            TimeoutStopSec = 10;
          };
        };
      };

      environment = {
        systemPackages = with pkgs; [
          enroll-fido-key
          pam_u2f
          yubikey-manager
          yubikey-personalization
          yubioath-flutter
        ];
      };

      security = {
        polkit.enable = true;
        pam = {
          u2f = {
            enable       = true;
            settings.cue = true;
          };

          services = {
            sddm.u2fAuth = true;
            kde.u2fAuth  = true;
            sudo.u2fAuth = true;
          };
        };
      };

      boot.initrd = mkIf (cfg.yubikey.luks-disk-uuid != null) {
        systemd.enable = true;
        kernelModules  = [ "vfat" "nls_cp437" "nls_iso8859-1" "usbhid" ];

        luks.devices = {
          "luks-${cfg.yubikey.luks-disk-uuid}" = {
            device            = "/dev/disk/by-uuid/${cfg.yubikey.luks-disk-uuid}";
            crypttabExtraOpts = [ "fido2-device=auto" ];
          };
        };
      };
    })

    # DOCKER
    (mkIf cfg.docker.enable {
      security.wrappers.docker-rootlesskit = {
        owner        = "root";
        group        = "root";
        capabilities = "cap_net_bind_service+ep";
        source       = "${pkgs.rootlesskit}/bin/rootlesskit";
      };

      virtualisation.docker.rootless = {
        enable            = true;
        setSocketVariable = true;
        daemon.settings   = {
          dns             = [ "10.0.2.3" ];
          host-gateway-ip = "10.0.2.2";
        };
      };

      systemd.user.services.docker.serviceConfig.Environment = [
        "DOCKERD_ROOTLESS_ROOTLESSKIT_DISABLE_HOST_LOOPBACK=false"
      ];

      # Little cheat allowing to have the same url both for the host and container when on two different networks.
      networking.hosts = mkIf cfg.docker.loopback-hack {
        "10.0.2.2" = [ "${cfg.name}.lan" "host.docker.internal" ];
      };

      networking.interfaces.lo.ipv4.addresses = mkIf cfg.docker.loopback-hack [
        { address = "127.0.0.1"; prefixLength = 8; }
        { address = "10.0.2.2"; prefixLength = 32; }
      ];
    })

    # VIRTUALISATION
    (mkIf cfg.virtualisation.enable {
      virtualisation = {
        libvirtd.enable            = true;
        spiceUSBRedirection.enable = true;
      };

      programs.virt-manager.enable           = true;
      users.groups.libvirtd.members = cfg.virtualisation.allowed-users;
    })
  ];
}