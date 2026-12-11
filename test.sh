#!/bin/bash
# Runs the tests. They use a fake photo library and never touch Photos.
set -euo pipefail
cd "$(dirname "$0")"

# SwiftPM's default build system fails to start with some Command Line Tools installations.
flags=(--build-system native)

# Without full Xcode, SwiftPM's native build system doesn't find Swift Testing by itself.
developer="$(xcode-select -p)"
if [[ "$developer" == */CommandLineTools ]]; then
    frameworks="$developer/Library/Developer/Frameworks"
    libraries="$developer/Library/Developer/usr/lib"
    flags+=(
        -Xswiftc -F -Xswiftc "$frameworks"
        -Xlinker -F -Xlinker "$frameworks"
        -Xlinker -rpath -Xlinker "$frameworks"
        -Xlinker -rpath -Xlinker "$libraries"
    )
fi

swift test "${flags[@]}" "$@"
