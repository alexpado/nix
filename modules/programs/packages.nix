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
        appflowy = {
          packages = [ appflowy ];
          tags = [ "desktop" ];
        };
        bitwarden = {
          packages = [ bitwarden-desktop ];
          tags = [ "desktop" ];
        };
        blanket = {
          packages = [ blanket ];
          tags = [ "desktop" ];
        };
        dotnet-sdk = {
          packages = [ dotnetCorePackages.sdk_8_0 ];
          tags = [ "developer" ];
        };
        ffmpeg = {
          packages = [ ffmpeg ];
          tags = [ "media" ];
        };
        gh = {
          packages = [ gh ];
          tags = [ "developer" ];
        };
        gimp = {
          packages = [ gimp-with-plugins ];
          tags = [ "desktop" ];
        };
        godot = {
          packages = [ godot-mono ];
          tags = [
            "desktop"
            "developer"
          ];
        };
        inkscape = {
          packages = [ inkscape ];
          tags = [ "desktop" ];
        };
        kate = {
          packages = [ kdePackages.kate ];
          tags = [ "desktop" ];
        };
        media-tools = {
          packages = [
            (mkMediaTool "cutmedia" true)
            (mkMediaTool "convertmedia" false)
          ];
          tags = [ "media" ];
        };
        moonlight = {
          packages = [ moonlight-qt ];
          tags = [
            "desktop"
            "gaming"
          ];
        };
        mpv = {
          packages = [ mpv ];
          tags = [ "desktop" ];
        };
        nextcloud = {
          packages = [ nextcloud-client ];
          tags = [ "desktop" ];
        };
        obs = {
          packages = [ obs-studio ];
          tags = [ "desktop" ];
        };
        onlyoffice = {
          packages = [ onlyoffice-desktopeditors ];
          tags = [ "desktop" ];
        };
        opencode = {
          packages = [ opencode ];
          tags = [ "developer" ];
        };
        scrcpy = {
          packages = [ scrcpy ];
          tags = [ "desktop" ];
        };
        thunderbird = {
          packages = [ thunderbird-bin ];
          tags = [ "desktop" ];
        };
        vesktop = {
          packages = [ vesktop ];
          tags = [ "desktop" ];
        };
        vlc = {
          packages = [ vlc ];
          tags = [ "desktop" ];
        };
      };
    in
    {
      options.machine.programs = lib.mapAttrs (name: program: {
        enable = (lib.mkEnableOption "support for ${name} on this machine") // {
          default = program.tags != [ ] && lib.all (tag: builtins.elem tag config.machine.tags) program.tags;
        };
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
                    name: program:
                    lib.optionals (machinePrograms.${name}.enable && config.programs.${name}.enable) program.packages
                  ) packages
                )
              );
            }
          )
        );
      };
    };
}
