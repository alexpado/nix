{ config, pkgs, ... }:

{
  security = {
    rtkit.enable = true;

    wrappers.docker-rootlesskit = {
      owner = "root";
      group = "root";
      capabilities = "cap_net_bind_service+ep";
      source = "${pkgs.rootlesskit}/bin/rootlesskit";
    };
  };

  virtualisation = {
    docker.rootless = {
      enable = true;
      setSocketVariable = true;
    };
  };

  systemd.network = {
    netdevs."10-docker" = {
      netdevConfig = {
        Kind = "dummy";
        Name = "docker";
      };
    };
    networks."10-docker" = {
      matchConfig.Name = "docker";
      networkConfig.Address = "198.18.0.1/24";
    };
  };

  networking = {
    useNetworkd = true;

    networkmanager.unmanaged = [ "docker" ];

    firewall = {
      trustedInterfaces = [ "docker" ];
    };
  };
}
