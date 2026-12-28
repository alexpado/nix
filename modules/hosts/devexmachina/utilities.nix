{
  flake.nixosModules.devexmachina-utilities = {
    programs.zsh.shellAliases = {
      freya = "sudo -iu freya";
      freyacode = "sudo -iu freya bash -lc 'cd /home/freya/workspace && exec opencode \"$@\"' --";
    };

    users.groups.freya-shared.members = [
      "alexpado"
      "freya"
    ];
    systemd.tmpfiles.rules = [
      "d /srv/shared 2770 root freya-shared -"
      "a /srv/shared - - - - u::rwx,g::rwx,o::---,d:u::rwx,d:g::rwx,d:o::---"
    ];
  };
}
