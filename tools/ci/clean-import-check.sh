#!/usr/bin/env bash
# Clean-install import on every pull request (#371). Packs the committed addon (git archive of HEAD,
# no native binaries: the C# kernels are the fallback) into a zip laid out like the release package,
# then runs the release clean-install check on it: a fresh project with no .godot/ class cache builds
# Release C#, imports headless, and boots the demo, failing on any engine or script error.
# A fresh project parses the editor plugin's script chain before the C# global classes are
# registered, which the CI import of godot/ (with its cache) does not catch.
# Usage: GODOT=/path/to/godot clean-import-check.sh [godot_project_dir: default godot]
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
src="$(realpath "${1:-$root/godot}")"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/stage/addons"
git -C "$root" archive --format=tar HEAD godot/addons/cohors | tar -x -C "$work/stage"
mv "$work/stage/godot/addons/cohors" "$work/stage/addons/cohors"
rmdir "$work/stage/godot/addons" "$work/stage/godot"
(cd "$work/stage" && python3 -I -c '
import os, sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w", zipfile.ZIP_DEFLATED) as z:
    for d, _, fs in os.walk("addons"):
        for f in fs:
            z.write(os.path.join(d, f))
' "$work/cohors-addon.zip")

"$root/tools/release/clean-install-check.sh" "$work/cohors-addon.zip" "$src"
