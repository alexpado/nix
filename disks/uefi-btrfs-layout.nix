{ device, encrypted }:
let
  filesystem = {
    type = "btrfs";
    subvolumes = {
      "@root".mountpoint = "/";
      "@home".mountpoint = "/home";
      "@nix".mountpoint = "/nix";
    };
  };
in
assert
  (
    builtins.match "/dev/disk/by-id/[a-zA-Z0-9._:+-]+" device != null
    && builtins.match ".*-part[0-9]+" device == null
    && !builtins.elem (baseNameOf device) [
      "."
      ".."
    ]
  )
  || throw "Disko requires a verified whole disk under /dev/disk/by-id/.";
{
  disko.devices.disk.system = {
    inherit device;
    type = "disk";
    content = {
      type = "gpt";
      partitions = {
        ESP = {
          size = "1G";
          type = "EF00";
          content = {
            type = "filesystem";
            format = "vfat";
            extraArgs = [
              "-F"
              "32"
            ];
            mountpoint = "/boot";
            mountOptions = [ "umask=0077" ];
          };
        };
        system = {
          size = "100%";
          content =
            if encrypted then
              {
                type = "luks";
                name = "cryptroot";
                extraFormatArgs = [
                  "--type"
                  "luks2"
                ];
                content = filesystem;
              }
            else
              filesystem;
        };
      };
    };
  };
}
