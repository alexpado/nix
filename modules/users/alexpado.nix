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
