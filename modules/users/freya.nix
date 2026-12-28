{
  flake.nixosModules.freya = { pkgs, ... }: {
    programs.zsh.enable = true;
    users.users.freya = {
      isNormalUser = true;
      shell = pkgs.zsh;
      programs = {
        gh.enable = true;
        opencode.enable = true;
      };
    };
  };
}
