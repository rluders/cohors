#!/usr/bin/env bash
# Capture the demo launcher's thumbnails (#489). Local only, not on CI: it opens each demo with
# rendering, waits a few seconds, saves godot/demo/<feature>/thumbnail.png (480 x 270), imports the
# new images and sets each entry's `thumbnail`. Review the images and commit only those that look
# good (with their .import file and the entry change); a demo without one keeps its placeholder card.
# Usage: GODOT=/path/to/godot capture-thumbnails.sh [--seconds N] [--variant 2|3] [feature ...]
#   e.g. capture-thumbnails.sh vision combat
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
godot="${GODOT:?set GODOT to the pinned Godot .NET editor}"
script="$root/tools/demo/capture-thumbnails.gd"
project="$root/godot"

"$godot" --path "$project" --resolution 1920x1080 -s "$script" -- "$@"
"$godot" --headless --path "$project" --import
"$godot" --headless --path "$project" -s "$script" -- --link "$@"
