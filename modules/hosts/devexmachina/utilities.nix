{
  flake.nixosModules.devexmachina-utilities =
    { lib, pkgs, ... }:
    let
      mkMediaTool =
        name: streamCopy:
        pkgs.writeShellApplication {
          inherit name;
          runtimeInputs = [ pkgs.ffmpeg ];
          text = ''
            if (( $# != 3 )); then
              printf 'Usage: %s FILE FROM TO\n' '${name}' >&2
              exit 64
            fi

            file=$1
            from=$2
            to=$3

            # Prefix relative paths so even names beginning with "-" are safe.
            [[ $file == /* ]] || file="./$file"
            if [[ ! -f $file ]]; then
              printf 'Input file not found: %s\n' "$file" >&2
              exit 66
            fi

            filename="''${file##*/}"
            if [[ $filename != *.* || $filename == *. ]]; then
              printf 'Input file must have an extension: %s\n' "$file" >&2
              exit 64
            fi

            output="''${file%.*}.cut.''${file##*.}"
            ffmpeg -ss "$from" -to "$to" -i "$file" ${lib.optionalString streamCopy "-c copy"} "$output"
          '';
        };
    in
    {
      users.users.alexpado.packages = [
        (mkMediaTool "cutmedia" true)
        (mkMediaTool "convertmedia" false)
      ];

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
