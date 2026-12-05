#!/usr/bin/env bash
set -euo pipefail
root_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
godot_bin="${GODOT_BIN:-$(command -v godot4 || command -v godot || true)}"
toolchain_dir="${SWAN_TOOLCHAIN_DIR:-$root_dir/.toolchain}"
if [[ -z "$godot_bin" || ! -x "$godot_bin" ]]; then
    echo "Set GODOT_BIN to the Godot 4.6.3 executable." >&2
    exit 2
fi
export JAVA_HOME="${JAVA_HOME:?Set JAVA_HOME to JDK 17.}"
export ANDROID_HOME="${ANDROID_HOME:?Set ANDROID_HOME to your Android SDK.}"
if [[ ! -x "$JAVA_HOME/bin/java" || ! -f "$ANDROID_HOME/platforms/android-36/android.jar" ||
        ! -d "$ANDROID_HOME/ndk/29.0.14206865" ]]; then
    echo "JDK or Android SDK packages are missing; see docs/building.md." >&2
    exit 2
fi
export GRADLE_USER_HOME="${GRADLE_USER_HOME:-$toolchain_dir/cache/gradle}"
export SWAN_BUILD=1
output_dir="$root_dir/builds/swan"
build_mode="${SWAN_BUILD_MODE:-release}"
case "$build_mode" in
    release)
        export_flag="--export-release"
        signing_values=0
        for variable in GODOT_ANDROID_KEYSTORE_RELEASE_PATH GODOT_ANDROID_KEYSTORE_RELEASE_USER GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD; do
            if [[ -n "${!variable:-}" ]]; then
                signing_values=$((signing_values + 1))
            fi
        done
        if [[ "$signing_values" -eq 0 ]]; then
            export_preset="Swan VibeLab"
            output_apk="${SWAN_APK_OUTPUT:-$output_dir/jaxs-war-release-unsigned.apk}"
            echo "Building unsigned intermediate APK. Sign it before external distribution."
        elif [[ "$signing_values" -eq 3 && -f "$GODOT_ANDROID_KEYSTORE_RELEASE_PATH" ]]; then
            export_preset="Swan"
            output_apk="${SWAN_APK_OUTPUT:-$output_dir/jaxs-war-swan.apk}"
        else
            echo "Set all three release keystore variables, or unset them for an unsigned intermediate." >&2
            exit 2
        fi
        ;;
    debug)
        export_flag="--export-debug"
        export_preset="Swan"
        output_apk="${SWAN_APK_OUTPUT:-$output_dir/jaxs-war-swan-debug.apk}"
        ;;
    *)
        echo "SWAN_BUILD_MODE must be release or debug, got: $build_mode" >&2
        exit 2
        ;;
esac
mkdir -p "$output_dir"
touch "$root_dir/builds/.gdignore"
sdk_view="$root_dir/builds/android-sdk"
mkdir -p "$sdk_view/platform-tools"
for directory in build-tools platforms cmdline-tools licenses ndk cmake; do
    if [[ -d "$ANDROID_HOME/$directory" ]]; then
        ln -sfn "$ANDROID_HOME/$directory" "$sdk_view/$directory"
    fi
done
adb_bin="${ADB_BIN:-$(command -v adb || true)}"
if [[ -z "$adb_bin" ]]; then
    adb_bin="$ANDROID_HOME/platform-tools/adb"
fi
if [[ ! -x "$adb_bin" ]]; then
    echo "Install Android platform-tools or set ADB_BIN." >&2
    exit 2
fi
ln -sfn "$adb_bin" "$sdk_view/platform-tools/adb"
export ANDROID_HOME="$sdk_view"
export PATH="$JAVA_HOME/bin:/usr/bin:$PATH"
bash "$root_dir/tools/build_swan_mesh.sh"
python3 "$root_dir/tools/prepare_swan_android.py"
"$godot_bin" --headless --path "$root_dir" --editor --import > "$output_dir/import.log" 2>&1
if rg -q 'SCRIPT ERROR|Parse Error|Compile Error' "$output_dir/import.log"; then
    cat "$output_dir/import.log"
    exit 1
fi
"$godot_bin" --headless --path "$root_dir" --script res://tools/check_actor_skins.gd > "$output_dir/actor-skins.log" 2>&1 || {
    cat "$output_dir/actor-skins.log"
    exit 1
}
"$godot_bin" --headless --path "$root_dir" "$export_flag" "$export_preset" "$output_apk" > "$output_dir/build-$build_mode.log" 2>&1 || {
    cat "$output_dir/build-$build_mode.log"
    exit 1
}
if rg -q 'SCRIPT ERROR|Export failed' "$output_dir/build-$build_mode.log"; then
    cat "$output_dir/build-$build_mode.log"
    exit 1
fi
export JAVA_HOME
manifest="$("$sdk_view/cmdline-tools/latest/bin/apkanalyzer" manifest print "$output_apk")"
if [[ "$manifest" != *'android:appCategory="0"'* || "$manifest" != *'android:isGame="true"'* ||
        "$manifest" == *'android.permission.BIND_ACCESSIBILITY_SERVICE'* ]]; then
    printf '%s\n' "$manifest" > "$output_dir/manifest-$build_mode.log"
    echo "APK manifest must declare a game and must not declare AccessibilityService." >&2
    exit 1
fi
printf '%s\n' "$manifest" > "$output_dir/manifest-$build_mode.log"
sha256sum "$output_apk"
