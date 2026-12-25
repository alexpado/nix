{ self, ... }:
{
  flake.nixosModules.workstation = { pkgs, ... }: {
    imports = with self.nixosModules; [
      base
      regional
      blue-midnight
      umbriel
      noctalia
      greeter
      workstation-mfa
    ];

    nixpkgs.config.allowUnfree = true;
    networking.networkmanager.enable = true;
    hardware.bluetooth.enable = true;
    hardware.graphics.enable = true;
    security.rtkit.enable = true;
    services = {
      pipewire = {
        enable = true;
        alsa.enable = true;
        alsa.support32Bit = true;
        pulse.enable = true;
      };
      printing.enable = true;
      gvfs.enable = true;
      gnome.gnome-keyring.enable = true;
    };
    security.pam.services.login.enableGnomeKeyring = true;
    security.polkit.enable = true;
    xdg.portal.extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
    environment.sessionVariables = {
      NIXOS_OZONE_WL = "1";
      TERMINAL = "alacritty";
    };
    environment.systemPackages = with pkgs; [
      alsa-utils
      appimage-run
      btop
      fastfetch
      gparted
      wget
      wl-clipboard
      zenity
      easyeffects
      wireguard-tools
      seahorse
    ];

    fonts = {
      fontDir.enable = true;
      packages = with pkgs; [
        freefont_ttf
        nerd-fonts.fira-code
        nerd-fonts.jetbrains-mono
        openmoji-color
      ];
      fontconfig.defaultFonts = {
        emoji = [ "OpenMoji Color" ];
        monospace = [ "FreeMono" ];
        sansSerif = [ "FreeSans" ];
        serif = [ "FreeSerif" ];
      };
    };
  };
}
