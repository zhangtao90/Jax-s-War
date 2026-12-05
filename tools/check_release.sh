#!/usr/bin/env bash
set -euo pipefail
root_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
godot_bin="${GODOT_BIN:-$(command -v godot4 || command -v godot || true)}"
if [[ -z "$godot_bin" || ! -x "$godot_bin" ]]; then
    echo "Set GODOT_BIN to Godot 4.6.3." >&2
    exit 2
fi
logs="$root_dir/builds/checks"
mkdir -p "$logs"
touch "$root_dir/builds/.gdignore"
"$godot_bin" --headless --path "$root_dir" --editor --import > "$logs/import.log" 2>&1 || {
    cat "$logs/import.log"
    exit 1
}
if rg -q 'SCRIPT ERROR|Parse Error|Compile Error|ERROR:' "$logs/import.log"; then
    cat "$logs/import.log"
    exit 1
fi
for check in check_actor_skins check_swan check_swan_flow check_field_release; do
    "$godot_bin" --headless --path "$root_dir" --fixed-fps 60 \
        --script "res://tools/$check.gd" > "$logs/$check.log" 2>&1 || {
        cat "$logs/$check.log"
        exit 1
    }
    if rg -q 'SCRIPT ERROR|Parse Error|Compile Error|^FAIL[ :]' "$logs/$check.log"; then
        cat "$logs/$check.log"
        exit 1
    fi
    tail -1 "$logs/$check.log"
done
