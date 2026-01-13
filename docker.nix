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
      daemon.settings = {
        dns = [ "10.0.2.3" ];
        host-gateway-ip = "10.0.2.2";
      };
    };
  };

  systemd.user.services.docker.serviceConfig.Environment = [
    "DOCKERD_ROOTLESS_ROOTLESSKIT_DISABLE_HOST_LOOPBACK=false"
  ];

  # Little cheat allowing to have the same url both for the host and container when on two different networks.
  networking.hosts = {
    "10.0.2.2" = [ "devexmachina.lan" "host.docker.internal" ];
  };

  networking.interfaces.lo.ipv4.addresses = [
    { address = "127.0.0.1"; prefixLength = 8; }
    { address = "10.0.2.2"; prefixLength = 32; }
  ];
}
