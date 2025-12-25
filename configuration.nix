# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).

{ config, pkgs, inputs, ... }:

let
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
  imports =
    [ # Include the results of the hardware scan.
      ./hardware-configuration.nix
      inputs.spicetify-nix.nixosModules.default
    ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  boot.initrd = {
    systemd.enable = true;
    kernelModules = [ "vfat" "nls_cp437" "nls_iso8859_1" "usbhid" ];

    luks.devices."luks-22b7c406-94d0-49cb-bb5a-a3d8fb0f67e8" = {
      device = "/dev/disk/by-uuid/22b7c406-94d0-49cb-bb5a-a3d8fb0f67e8";
      crypttabExtraOpts = [ "fido2-device=auto" ];
    };
  };

  fileSystems."/mnt/internal_ssd" = {
    device = "/dev/disk/by-uuid/aac75dce-2b5f-479e-8aaf-54f95e39b7e3";
    fsType = "ext4";
    options = [ "defaults" "nofail" "user" ];
  };

  networking = {
    hostName = "devexmachina";
    networkmanager.enable = true;
  };

  time.timeZone = "Europe/Paris";

  i18n = {
    defaultLocale = "en_US.UTF-8";

    extraLocaleSettings = {
      LC_ADDRESS = "fr_FR.UTF-8";
      LC_IDENTIFICATION = "fr_FR.UTF-8";
      LC_MEASUREMENT = "fr_FR.UTF-8";
      LC_MONETARY = "fr_FR.UTF-8";
      LC_NAME = "fr_FR.UTF-8";
      LC_NUMERIC = "fr_FR.UTF-8";
      LC_PAPER = "fr_FR.UTF-8";
      LC_TELEPHONE = "fr_FR.UTF-8";
      LC_TIME = "fr_FR.UTF-8";
    };
  };

  services = {
    xserver = {
      enable = true;
      xkb = {
        layout = "us";
        variant = "intl";
      };
    };

    displayManager.sddm.enable = true;
    desktopManager.plasma6.enable = true;
    pcscd.enable = true;

    udev = {
      packages = with pkgs; [
        yubikey-personalization
        libfido2
      ];
    };
  };

  systemd.user.services.polkit-kde-authentication-agent-1 = {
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

  console.keyMap = "us-acentos";

  services = {
    printing.enable = true;

    pipewire = {
      enable = true;
      alsa.enable = true;
      alsa.support32Bit = true;
      pulse.enable = true;
    };
  };

  fonts = {
    fontDir.enable = true;

    fontconfig = {
      defaultFonts = {
        emoji = [ "OpenMoji Color" ];
        monospace = [ "FreeMono" ];
        sansSerif = [ "FreeSans" ];
        serif = [ "FreeSerif" ];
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

  security = {
    rtkit.enable = true;
    polkit.enable = true;

    wrappers.docker-rootlesskit = {
      owner = "root";
      group = "root";
      capabilities = "cap_net_bind_service+ep";
      source = "${pkgs.rootlesskit}/bin/rootlesskit";
    };

    pam = {
      services = {
        login.u2fAuth = true;
        sddm.u2fAuth = true;
        kde.u2fAuth = true;
        sudo.u2fAuth = true;
      };

      u2f.settings = {
        cue = true;
      };
    };
  };

  users.users.alexpado = {
    isNormalUser = true;
    description = "Alexandre PADOVAN";
    extraGroups = [ "networkmanager" "wheel" ];
    packages = with pkgs; [
      appflowy
      android-tools
      bitwarden-desktop
      gimp-with-plugins
      inkscape
      jetbrains-toolbox
      kdePackages.kate
      mongodb-compass
      nextcloud-client
      parsec-bin
      scrcpy
      thunderbird-bin
      vesktop
      vial
    ];
    shell = pkgs.zsh;
  };

  environment.systemPackages = with pkgs; [
    fastfetch
    fzf
    git
    nodejs_24
    pam_u2f
    pciutils
    usbutils
    wget
    yubikey-manager
    yubikey-personalization
    yubioath-flutter
    wireguard-tools
  ];

  virtualisation = {
    docker.rootless = {
      enable = true;
      setSocketVariable = true;
    };
  };

  programs = {
    spicetify = let
      spicePkgs = inputs.spicetify-nix.legacyPackages.${pkgs.system};
    in {
      enable = true;
      theme = spicePkgs.themes.matte;

      enabledExtensions = with spicePkgs.extensions; [
        oneko
        hidePodcasts
      ];
    };

    firefox = {
      enable = true;
    };

    gnupg = {
      agent = {
        enable = true;
        enableSSHSupport = true;
        enableExtraSocket = true;
      };
    };

    git = {
      enable = true;
      config = {
        user = {
          name = "Alexandre Padovan";
          email = "contact@alexpado.fr";
          signingKey = "93BA35487DB67B26"; # Your [SC] key ID
        };
        commit = {
          gpgSign = true;
        };
        tag = {
          gpgSign = true;
        };
        gpg = {
          program = "${pkgs.gnupg}/bin/gpg2";
        };
      };
    };

    zsh = {
      enable = true;

      autosuggestions.enable = true;
      enableCompletion = true;

      ohMyZsh = {
        enable = true;
        plugins = [ "git" "fzf-tab" "gpg-agent"];
        theme = "headline";
        custom = "${zsh-custom-dir}";
      };

      interactiveShellInit = ''
        # disable sort when completing `git checkout`
        zstyle ':completion:*:git-checkout:*' sort false
        # set descriptions format to enable group support
        zstyle ':completion:*:descriptions' format '[%d]'
        # preview directory's content with eza or ls when completing cd
        zstyle ':fzf-tab:complete:cd:*' fzf-preview 'ls -al $realpath'
    '';

      shellAliases = {
        cln = "sudo nix-collect-garbage -d && sudo nix-store --gc && sudo nix-store --optimise && sudo nixos-rebuild boot";
        upd = "sudo nixos-rebuild switch && sudo nix-channel --update && sudo nixos-rebuild switch --upgrade";
        bld = "sudo nixos-rebuild switch";
      };

      syntaxHighlighting.enable = true;
    };

  };

  system.stateVersion = "25.05";

  nixpkgs.config.allowUnfree = true;
  nix.settings.experimental-features = [ "nix-command" "flakes" ];
}
