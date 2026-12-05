#!/usr/bin/env bash
set -euo pipefail
root_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
godot_bin="${GODOT_BIN:-}"
if [[ -z "$godot_bin" ]]; then
    godot_bin="$(command -v godot4 || command -v godot || true)"
    if [[ -x "$HOME/.local/bin/godot" ]]; then
        godot_bin="$HOME/.local/bin/godot"
    fi
fi
if [[ -z "$godot_bin" ]]; then
    printf 'Godot not found. Install Godot 4.6.3 or set GODOT_BIN to its executable.\n' >&2
    exit 1
fi
if [[ ! -f "$root_dir/.godot/global_script_class_cache.cfg" || ! -d "$root_dir/.godot/imported" ]]; then
    "$godot_bin" --headless --path "$root_dir" --editor --import
fi
if [[ "${1:-}" == "--mr" ]]; then
    shift
    if [[ $# -eq 0 || "$1" == --* ]]; then
        exec "$godot_bin" --path "$root_dir" "$@" -- --mr
    fi
    terrain="$1"
    shift
    case "$terrain" in
        a|b|c) terrain_arg="--terrain-$terrain" ;;
        *) terrain_arg="--terrain=$(realpath -m -- "$terrain")" ;;
    esac
    exec "$godot_bin" --path "$root_dir" "$@" res://game/mr_setup.tscn -- "$terrain_arg"
fi
exec "$godot_bin" --path "$root_dir" "$@"
