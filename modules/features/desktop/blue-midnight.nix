{
  flake.nixosModules.blue-midnight._module.args.midnight = {
    background = "#1b2327";
    normal = {
      black = "#161616";
      red = "#cc2a1b";
      green = "#86c100";
      yellow = "#dea300";
      blue = "#0087de";
      magenta = "#702eb6";
      cyan = "#00bef9";
      white = "#dbdbdb";
    };
    bright = {
      black = "#2e2e2e";
      red = "#ed7665";
      green = "#beed7d";
      yellow = "#ffd65a";
      blue = "#47b7ff";
      magenta = "#966dd1";
      cyan = "#9feaff";
      white = "#fcfcfc";
    };
  };
}
