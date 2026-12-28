#!/usr/bin/env bash
# shellcheck disable=SC2016
set -euo pipefail

desktop=$(yq -p toml -o json '.' "$1")
settings=$(yq -p toml -o json '.' "$2/settings.toml")

jq -e --argjson desktop "$desktop" --argjson shell "$settings" '
    def contains_name($name): index($name) != null;
    .primary == $desktop.colors.accent_primary
    and .surface == $desktop.colors.background
    and $desktop.general.autostart == ["noctalia-start"]
    and $shell.shell.polkit_agent == true
    and $shell.widget.network.vpn_status == "both"
    and ($shell.bar.default.end | contains_name("network"))
    and ($shell.bar.default | any((.start // []), (.center // []), (.end // []); contains_name("turbo")))
' palette.json

jq -e '
    (reduce .workspace[] as $workspace ({}; .[$workspace.name] = $workspace.home_output)) as $homes
    | .keybinds as $keys
    | [
        ["1", "dashboard", "test-panel"], ["2", "discord", "test-panel"],
        ["3", "music", "test-panel"], ["4", "console", "test-secondary"],
        ["5", "code", "test-main"], ["6", "browsing", "test-secondary"],
        ["7", "7", null], ["8", "8", null],
        ["9", "moonlight", "test-main"], ["0", "bitwarden", "test-panel"]
      ]
    | all(.[]; . as [$digit, $name, $output]
        | (if $output == null then
            {home: ($homes | has($name) | not), target: ($name + " --create")}
           else {home: ($homes[$name] == $output), target: $name} end) as $workspace
        | $workspace.home
          and $keys["Mod+\($digit)"] == "workspace-switch \($workspace.target)"
          and $keys["Mod+Shift+\($digit)"] == "window-move-to-workspace \($workspace.target)")
' <<< "$desktop"
