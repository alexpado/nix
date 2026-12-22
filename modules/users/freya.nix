{
  flake.nixosModules.freya = { pkgs, ... }: {
    programs.zsh.enable = true;
    users.users.freya = {
      isNormalUser = true;
      shell = pkgs.zsh;
      packages = with pkgs; [
        ffmpeg
        opencode
        gh
      ];
    };
  };
}
