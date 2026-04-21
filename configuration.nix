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

  nix-flatpak = builtins.fetchTarball {
    url = "https://github.com/gmodena/nix-flatpak/archive/v0.7.0.tar.gz";
    sha256 = "sha256:1jsxx20jv2dmf75563i9ldyva99d0qcls2rm424ikx83hnasx47d";
  };
in
{
  imports =
    [ # Include the results of the hardware scan.
      ./hardware-configuration.nix
      ./fido.nix
      ./docker.nix
      ./hardware-accel.nix
      ./mounts.nix
      inputs.spicetify-nix.nixosModules.default
      "${nix-flatpak}/modules/nixos.nix"
    ];

  hardware.bluetooth.enable = true;
  hardware.opentabletdriver.enable = true;

  boot = {
    kernelPackages = pkgs.linuxPackages_latest;
    kernelModules = [ "msr" "cpuid" ];
    loader = {
      systemd-boot.enable = true;
      efi.canTouchEfiVariables = true;
    };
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

  console.keyMap = "us-acentos";

  services = {
    pipewire = {
      enable = true;
      alsa.enable = true;
      alsa.support32Bit = true;
      pulse.enable = true;
    };

    xserver = {
      enable = true;
      xkb = {
        layout = "us";
        variant = "intl";
      };
      videoDrivers = [ "modesetting" ];
    };

    udev = {
      extraRules = ''
        KERNEL=="msr*", GROUP="msr", MODE="0440"
      '';
      packages = [ pkgs.vial ];
    };

    flatpak = {
      enable = true;
      packages = [
        "sh.ppy.osu"
      ];
    };

    printing.enable = true;
    displayManager.sddm.enable = true;
    desktopManager.plasma6.enable = true;
    pcscd.enable = true;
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
  };

  users = {
    groups.msr = {};

    users.alexpado = {
      isNormalUser = true;
      description = "Alexandre PADOVAN";
      extraGroups = [ "networkmanager" "wheel" "msr" ];
      packages = with pkgs; [
        appflowy
        bitwarden-desktop
        blanket
        cpu-energy-meter
        dolphin-emu
        ffmpeg
        gimp-with-plugins
        inkscape
        jetbrains-toolbox
        kdePackages.kate
        kdePackages.yakuake
        modrinth-app
        mongodb-compass
        moonlight-qt
        mpv
        nextcloud-client
        obs-studio
        onlyoffice-desktopeditors
        parsec-bin
        scrcpy
        teams-for-linux
        thunderbird-bin
        vesktop
        vlc
        vscode
        yarn-berry
      ];
      shell = pkgs.zsh;
    };
  };

  environment = {
    sessionVariables.NIXOS_OZONE_WL = "1";
    systemPackages = with pkgs; [
      alsa-utils
      android-tools
      appimage-run
      btop
      btrfs-progs
      easyeffects
      fastfetch
      fzf
      git
      gparted
      htop
      lm_sensors
      nodejs_24
      pam_u2f
      pciutils
      usbutils
      vial
      wget
      wl-clipboard
      wireguard-tools
      xkill
      zenity
    ];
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

  networking = {
    firewall = {
      enable = true;
      trustedInterfaces = [ "wireguard" "enp1s0" "enp0s20f0u4u2" ];
    };
  };

  system.stateVersion = "25.05";

  nixpkgs.config.allowUnfree = true;
  nix.settings.experimental-features = [ "nix-command" "flakes" ];
}
