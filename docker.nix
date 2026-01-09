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
}
