set -eu
file=/sys/devices/system/cpu/intel_pstate/no_turbo
[[ $# == 1 && ( $1 == 0 || $1 == 1 ) ]] || exit 2
[[ -f $file && -w $file ]] || exit 1
printf '%s\n' "$1" > "$file"
[[ $(< "$file") == "$1" ]]
