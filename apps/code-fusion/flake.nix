{
  description = "CodeFusion Prebuilt";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, utils }:
    utils.lib.eachDefaultSystem (system:
      let
        pkgs = import nixpkgs { inherit system; };

        pname = "code-fusion";
        version = "1.2.0";
      in
      {
        packages.default = pkgs.stdenv.mkDerivation {
          inherit pname version;

          src = pkgs.fetchurl {
            url = "https://github.com/S8N02000/CodeFusion/releases/download/${version}/linux_x86_64.zip";
            hash = "sha256-6TuCCggBrKwDQ1c78Rxw2ycG2FolZYwvk2l8qAMou2I=";
          };

          nativeBuildInputs = with pkgs; [
            unzip
            autoPatchelfHook
            wrapGAppsHook3
            copyDesktopItems
          ];

          buildInputs = with pkgs; [
            gtk3
            glib
            libepoxy
            libxkbcommon
            pango
            cairo
            atk
            at-spi2-core
            gdk-pixbuf
            harfbuzz
            xorg.libX11
          ];

          desktopItems = [
            (pkgs.makeDesktopItem {
              name = "code-fusion";
              desktopName = "Code Fusion";
              exec = "code-fusion";
              icon = "code-fusion"; # This matches the filename we save in share/icons
              comment = "Fusing code and creativity";
              categories = [ "Development" "Utility" ];
              terminal = false;
            })
          ];

          unpackPhase = ''
            unzip $src
            cd "Code Fusion"
          '';

          installPhase = ''
            runHook preInstall

            # Create destination paths
            mkdir -p $out/opt/code-fusion
            mkdir -p $out/bin
            mkdir -p $out/share/icons/hicolor/256x256/apps

            # Copy all files
            cp -r ./* $out/opt/code-fusion/

            # Link the binary to bin/ so it's in the PATH
            ln -s $out/opt/code-fusion/code_fusion $out/bin/code-fusion

            # 3. Copy the icon to the standard Linux path
            # This allows the desktop entry to find it by name
            cp "$out/opt/code-fusion/data/flutter_assets/assets/images/app_icon.png" \
               "$out/share/icons/hicolor/256x256/apps/code-fusion.png"

            runHook postInstall
          '';

          meta = with pkgs.lib; {
            description = "CodeFusion application (Prebuilt)";
            homepage = "https://github.com/S8N02000/CodeFusion";
            mainProgram = "code-fusion";
            platforms = [ "x86_64-linux" ];
          };
        };
      }
    );
}
