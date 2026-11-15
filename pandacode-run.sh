#!/bin/sh
set -eu

GODOT_BIN="${GODOT_BIN:-}"
if [ -z "$GODOT_BIN" ] && [ -f "godot_path.txt" ]; then
  GODOT_BIN="$(tr -d '\r\n' < godot_path.txt)"
fi
if [ -z "$GODOT_BIN" ] && [ -x "/d/Godot_v4.7.1-stable_mono_win64/Godot_v4.7.1-stable_mono_win64/Godot_v4.7.1-stable_mono_win64.exe" ]; then
  GODOT_BIN="/d/Godot_v4.7.1-stable_mono_win64/Godot_v4.7.1-stable_mono_win64/Godot_v4.7.1-stable_mono_win64.exe"
fi
if [ -z "$GODOT_BIN" ]; then
  GODOT_BIN="godot"
fi

if [ ! -d ".godot/imported" ]; then
  "$GODOT_BIN" --headless --import --path .
fi

exec "$GODOT_BIN" --path . "$@"
