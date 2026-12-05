# Godot 4.6.3 Android Vulkan lifecycle fix

These arm64 AARs are built from the official Godot `4.6.3-stable` tag
(`35e80b3a8822a9df9be390814b62f44c0a9c69e8`) with:

1. Official commit `ac44253866bcede0ca212295d1f09005d942ac77`
   (`Fix issue causing the engine to crash when starting while the screen is off`).
2. Official commit `31f45b342762a10b6f34636afdb030160ac25f0d`
   (`Fix regressions ... introduced by #121670`).
3. A PICO-specific guard in `GodotVulkanRenderView.onActivityResumed()`:
   do not authorize Vulkan renderer initialization while
   `PowerManager.isInteractive()` is false. A later real Resume initializes
   the renderer normally.

The PICO guard is required because Swan emits a transient
`ON_CREATE -> ON_START -> ON_RESUME -> ON_PAUSE -> ON_STOP` sequence while
the proximity sensor reports far. The first Resume occurs with the screen
non-interactive.

Build inputs:

- JDK 17
- Android NDK `29.0.14206865`
- Android API 29
- `platform=android`, `arch=arm64`
- Godot targets `template_debug` and `template_release`

Checksums:

```text
69ae3fb37134f016f092d73e07b5b93916247fc4979442f1c2e9b49531128e46  godot-lib.template_debug.aar
d127fcead3a3d11015dbc7d3d07f772ca4bbd09a4ae6ef17b279de78c1021ba6  godot-lib.template_release.aar
```

The complete diff against the pinned official base is provided as
[`lifecycle.patch`](lifecycle.patch), including both upstream changes and
the PICO guard. To rebuild on Linux with JDK 17, the NDK above, and SCons:

```bash
git clone https://github.com/godotengine/godot.git
cd godot
git checkout 35e80b3a8822a9df9be390814b62f44c0a9c69e8
git apply /path/to/Jax-s-War/android/godot-vulkan-fix/lifecycle.patch
scons platform=android arch=arm64 target=template_debug ndk_platform=android-29
scons platform=android arch=arm64 target=template_release ndk_platform=android-29
cd platform/android/java
./gradlew generateGodotTemplates
```

Use the generated AARs from `bin/` in the Godot source tree. A rebuild on
a different host is not guaranteed to have byte-identical AAR checksums;
review the build and update `tools/prepare_swan_android.py` checksums when
deliberately replacing the supplied artifacts.

Godot Engine is distributed under the MIT license. Full engine copyright,
authors and third-party notices are included in the repository's `licenses/`
directory. The modified source is available through the pinned official
source and complete patch.
