{ config, pkgs, inputs, ... }:

let
  nix-flatpak = builtins.fetchTarball {
    url = "https://github.com/gmodena/nix-flatpak/archive/v0.7.0.tar.gz";
    sha256 = "sha256:1jsxx20jv2dmf75563i9ldyva99d0qcls2rm424ikx83hnasx47d";
  };
in
{
  imports = [
    ./hardware-configuration.nix
    ./preferences.nix
    ./mounts.nix
    inputs.spicetify-nix.nixosModules.default
    "${nix-flatpak}/modules/nixos.nix"
  ];

  preferences = {
    name  = "devexmachina";
    tmpfs = true;

    developer = {
      name  = "Alexandre Padovan";
      email = "contact@alexpado.fr";
      keyid = "6EFFE60D08D45316";
    };

    yubikey = {
      enable              = true;
      lock-when-unplugged = true;
      luks-disk-uuid      = "5e258dd9-40db-4a0f-aeb2-39d125c4e29b";
    };

    docker = {
      enable        = true;
      loopback-hack = true;
    };

    virtualisation = {
      enable = true;
      allowed-users = [ "alexpado" ];
    };
  };

  hardware = {
    bluetooth.enable = true;
    opentabletdriver.enable = true;
  };

  services = {
    udev.packages = [ pkgs.vial ];

    flatpak = {
      enable = true;
      packages = [ "sh.ppy.osu" ];
    };
  };

  users = {
    users.alexpado = {
      isNormalUser = true;
      description = "Alexandre PADOVAN";
      extraGroups = [ "networkmanager" "wheel" "msr" ];
      packages = with pkgs; [
        appflowy
        bitwarden-desktop
        blanket
        ffmpeg
        gimp-with-plugins
        inkscape
        kdePackages.kate
        kdePackages.yakuake
        modrinth-app
        moonlight-qt
        mpv
        nextcloud-client
        obs-studio
        onlyoffice-desktopeditors
        scrcpy
        thunderbird-bin
        vesktop
        vlc
      ];
      shell = pkgs.zsh;
    };
  };

  environment = {
    systemPackages = with pkgs; [
      easyeffects
      fzf
      vial
      wireguard-tools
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
