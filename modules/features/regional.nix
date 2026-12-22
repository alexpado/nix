{
  flake.nixosModules.regional = { lib, ... }: {
    i18n.extraLocaleSettings = lib.genAttrs [
      "LC_ADDRESS"
      "LC_IDENTIFICATION"
      "LC_MEASUREMENT"
      "LC_MONETARY"
      "LC_NAME"
      "LC_NUMERIC"
      "LC_PAPER"
      "LC_TELEPHONE"
      "LC_TIME"
    ] (_: "fr_FR.UTF-8");
    console.keyMap = "us-acentos";
    services.xserver.xkb = {
      layout = "us";
      variant = "intl";
    };
  };
}
