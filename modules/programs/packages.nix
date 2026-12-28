{
  flake.nixosModules.user-packages =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      machinePrograms = config.machine.programs;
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
      packages = with pkgs; {
        appflowy = [ appflowy ];
        bitwarden = [ bitwarden-desktop ];
        blanket = [ blanket ];
        dotnet-sdk = [ dotnetCorePackages.sdk_8_0 ];
        ffmpeg = [ ffmpeg ];
        gh = [ gh ];
        gimp = [ gimp-with-plugins ];
        godot = [ godot-mono ];
        inkscape = [ inkscape ];
        kate = [ kdePackages.kate ];
        media-tools = [
          (mkMediaTool "cutmedia" true)
          (mkMediaTool "convertmedia" false)
        ];
        moonlight = [ moonlight-qt ];
        mpv = [ mpv ];
        nextcloud = [ nextcloud-client ];
        obs = [ obs-studio ];
        onlyoffice = [ onlyoffice-desktopeditors ];
        opencode = [ opencode ];
        scrcpy = [ scrcpy ];
        thunderbird = [ thunderbird-bin ];
        vesktop = [ vesktop ];
        vlc = [ vlc ];
      };
    in
    {
      options.machine.programs = lib.mapAttrs (name: _: {
        enable = lib.mkEnableOption "support for ${name} on this machine";
      }) packages;

      options.users.users = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule (
            { config, ... }:
            {
              options.programs = lib.mapAttrs (name: _: {
                enable = lib.mkEnableOption "${name} for this user";
              }) packages;
              config.packages = lib.mkIf config.enable (
                lib.concatLists (
                  lib.mapAttrsToList (
                    name: programPackages:
                    lib.optionals (machinePrograms.${name}.enable && config.programs.${name}.enable) programPackages
                  ) packages
                )
              );
            }
          )
        );
      };
    };
}
