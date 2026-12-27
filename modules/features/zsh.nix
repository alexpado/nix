{
  flake.nixosModules.zsh =
    { pkgs, ... }:
    let
      headline = pkgs.fetchFromGitHub {
        owner = "Moarram";
        repo = "headline";
        rev = "5bd5027559df7b584496baae7bc3a19f20294baf";
        hash = "sha256-1x3kiQg/uxzv8t0RIYIBUsqSHdzodElZ5U7UfUM6g+w=";
      };
      fzf-tab = pkgs.fetchFromGitHub {
        owner = "Aloxaf";
        repo = "fzf-tab";
        rev = "2abe1f2f1cbcb3d3c6b879d849d683de5688111f";
        hash = "sha256-zc9Sc1WQIbJ132hw73oiS1ExvxCRHagi6vMkCLd4ZhI=";
      };
    in
    {
      environment.systemPackages = [ pkgs.fzf ];
      programs.zsh = {
        enable = true;
        enableCompletion = true;
        autosuggestions.enable = true;
        syntaxHighlighting.enable = true;
        shellAliases = {
          bld = ''sudo nixos-rebuild switch --flake ".#$(hostname -s)"'';
          upd = "sudo systemctl --verbose start gitops@latest.service";
          updpkgs = "nix flake update";
          cln = "sudo systemctl start nix-gc.service";
          opt = "sudo nix-store --optimise";
        };
        ohMyZsh = {
          enable = true;
          plugins = [
            "git"
            "fzf-tab"
            "gpg-agent"
          ];
          theme = "headline";
          custom = toString (
            pkgs.runCommand "zsh-custom" { } ''
              mkdir -p "$out"/{themes,plugins}
              ln -s ${headline}/headline.zsh-theme "$out/themes/"
              ln -s ${fzf-tab} "$out/plugins/fzf-tab"
            ''
          );
        };
        interactiveShellInit = ''
          zstyle ':completion:*:git-checkout:*' sort false
          zstyle ':completion:*:descriptions' format '[%d]'
          zstyle ':fzf-tab:complete:cd:*' fzf-preview 'ls -al $realpath'
        '';
      };
    };
}
