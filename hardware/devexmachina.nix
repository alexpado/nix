{
  config,
  lib,
  modulesPath,
  ...
}:
{
  imports = [ (modulesPath + "/installer/scan/not-detected.nix") ];
  boot.initrd.availableKernelModules = [
    "xhci_pci"
    "ahci"
    "nvme"
    "usbhid"
    "usb_storage"
    "sd_mod"
    "sr_mod"
    "sdhci_pci"
  ];
  boot.kernelModules = [ "kvm-intel" ];
  boot.initrd.luks.devices."luks-5e258dd9-40db-4a0f-aeb2-39d125c4e29b" = {
    device = "/dev/disk/by-uuid/5e258dd9-40db-4a0f-aeb2-39d125c4e29b";
    bypassWorkqueues = true;
    allowDiscards = true;
  };
  fileSystems."/" = {
    device = "/dev/disk/by-uuid/2b6f057e-0b05-4b98-b5d1-c87d52d6c01e";
    fsType = "ext4";
  };
  fileSystems."/boot" = {
    device = "/dev/disk/by-uuid/8E65-C63C";
    fsType = "vfat";
    options = [
      "fmask=0077"
      "dmask=0077"
    ];
  };
  networking.useDHCP = lib.mkDefault true;
  nixpkgs.hostPlatform = "x86_64-linux";
  hardware.cpu.intel.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;

  desktop.outputs = {
    panel = "Samsung Electric Company S24D330 0x5A5A5131";
    main = "Acer Technologies XF240Q P 0x920033F4";
    secondary = "eDP-1";
  };

  desktop.pihole.enable = true;
}
