{
  flake.nixosModules.machine-tags = { lib, ... }: {
    options.machine.tags = lib.mkOption {
      type = lib.types.listOf (
        lib.types.enum [
          "desktop"
          "developer"
          "gaming"
          "media"
          "server"
        ]
      );

      default = [ ];
      description = "Machine capabilities for optional programs.";
    };
  };
}
