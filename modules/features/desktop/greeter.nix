{
  flake.nixosModules.greeter = { config, ... }: {
    services.displayManager.noctalia-greeter = {
      enable = true;
      settings.session.default = "Umbriel";
      settings.keyboard = { inherit (config.services.xserver.xkb) layout variant; };
    };
  };
}
