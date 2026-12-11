version="$(sw_vers -productVersion)"
if (( ${version%%.*} < 27 )); then
    echo "Hold Still requires macOS 27 or later. This Mac has macOS $version, which isn't supported." >&2
    exit 1
fi
