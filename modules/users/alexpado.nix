{ self, ... }:
{
  flake.nixosModules.alexpado = { pkgs, ... }: {
    imports = [ self.nixosModules.zsh ];
    users.users.alexpado = {
      isNormalUser = true;
      description = "Alexandre PADOVAN";
      extraGroups = [
        "networkmanager"
        "wheel"
      ];
      shell = pkgs.zsh;
      programs = {
        appflowy.enable = true;
        bitwarden.enable = true;
        blanket.enable = true;
        dotnet-sdk.enable = true;
        ffmpeg.enable = true;
        gimp.enable = true;
        godot.enable = true;
        inkscape.enable = true;
        kate.enable = true;
        media-tools.enable = true;
        moonlight.enable = true;
        mpv.enable = true;
        nextcloud.enable = true;
        obs.enable = true;
        onlyoffice.enable = true;
        scrcpy.enable = true;
        thunderbird.enable = true;
        vesktop.enable = true;
        vial.enable = true;
        vlc.enable = true;
      };
    };
  };

  flake.nixosModules.signing = { pkgs, ... }: {
    programs.git = {
      enable = true;
      config = {
        user = {
          name = "Alexandre Padovan";
          email = "contact@alexpado.fr";
          signingKey = "6EFFE60D08D45316";
        };
        commit.gpgSign = true;
        tag.gpgSign = true;
        gpg.program = "${pkgs.gnupg}/bin/gpg2";
      };
    };
  };
}
