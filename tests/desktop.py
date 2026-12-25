import json
import sys
import tomllib
from pathlib import Path

desktop = tomllib.loads(Path(sys.argv[1]).read_text())
shell = tomllib.loads((Path(sys.argv[2]) / "settings.toml").read_text())
palette = json.loads(Path("palette.json").read_text())

assert palette["primary"] == desktop["colors"]["accent_primary"]
assert palette["surface"] == desktop["colors"]["background"]
assert desktop["general"]["autostart"] == ["noctalia-start"]
assert shell["shell"]["polkit_agent"]
assert shell["widget"]["network"]["vpn_status"] == "both"
assert "network" in shell["bar"]["default"]["end"]
assert any(
    "turbo" in shell["bar"]["default"].get(region, [])
    for region in ("start", "center", "end")
)

homes = {ws["name"]: ws["home_output"] for ws in desktop["workspace"]}
names = "dashboard discord music console code browsing 7 8 moonlight bitwarden"
for digit, name in zip("1234567890", names.split(), strict=True):
    target = name
    if digit in "78":
        assert name not in homes
        target += " --create"
    elif digit in "59":
        assert homes[name] == "test-main"
    elif digit in "46":
        assert homes[name] == "test-secondary"
    else:
        assert homes[name] == "test-panel"
    assert desktop["keybinds"][f"Mod+{digit}"] == f"workspace-switch {target}"
    assert desktop["keybinds"][f"Mod+Shift+{digit}"] == f"window-move-to-workspace {target}"
