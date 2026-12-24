{
  flake.nixosModules.intel-graphics = { pkgs, ... }: {
    hardware = {
      enableRedistributableFirmware = true;
      graphics = {
        enable = true;
        extraPackages = with pkgs; [
          intel-media-driver # For Broadwell (2014) or newer processors. LIBVA_DRIVER_NAME=iHD
          intel-vaapi-driver # For older processors. LIBVA_DRIVER_NAME=i965
          vpl-gpu-rt # QSV
        ];
      };

      cpu.intel.updateMicrocode = true;
    };
    environment.sessionVariables.LIBVA_DRIVER_NAME = "iHD";
  };
}
