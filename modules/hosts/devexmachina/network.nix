{
  flake.nixosModules.devexmachina-network = { pkgs, config, ... }: {
    networking = {
      firewall.trustedInterfaces = [
        "wireguard"
        "enp1s0"
        "enp0s20f0u4u2"
      ];
      hosts."10.0.2.2" = [
        "${config.networking.hostName}.lan"
        "host.docker.internal"
      ];
      interfaces.lo.ipv4.addresses = [
        {
          address = "127.0.0.1";
          prefixLength = 8;
        }
        {
          address = "10.0.2.2";
          prefixLength = 32;
        }
      ];
    };
    security.wrappers.docker-rootlesskit = {
      owner = "root";
      group = "root";
      capabilities = "cap_net_bind_service+ep";
      source = "${pkgs.rootlesskit}/bin/rootlesskit";
    };
    virtualisation.docker.rootless.daemon.settings = {
      dns = [ "10.0.2.3" ];
      host-gateway-ip = "10.0.2.2";
    };
    systemd.user.services.docker.serviceConfig.Environment = [
      "DOCKERD_ROOTLESS_ROOTLESSKIT_DISABLE_HOST_LOOPBACK=false"
    ];
  };
}
