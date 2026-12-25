if (( EUID == 0 )); then
    echo "Run this as the account being enrolled." >&2
    exit 1
fi
umask 077
dir="''${XDG_CONFIG_HOME:-$HOME/.config}/Yubico"
mkdir -p "$dir"
dest="$dir/u2f_keys"
if [[ -e "$dest" || -L "$dest" ]]; then
    echo "Enrollment already exists; refusing to replace it." >&2
    exit 1
fi
tmp=$(mktemp "$dir/.enrollment.XXXXXXXX")
trap 'rm -f "$tmp"' EXIT
pamu2fcfg -u "$(id -un)" > "$tmp"
test -s "$tmp"
ln -T "$tmp" "$dest"
