"""Install the matching official Godot Gradle template once."""
import os
import hashlib
import pathlib
import shutil
import zipfile

root = pathlib.Path(__file__).resolve().parents[1]
build = root / "android/build"
templates = pathlib.Path(os.environ.get(
    "GODOT_EXPORT_TEMPLATES_DIR",
    str(pathlib.Path.home() / ".local/share/godot/export_templates/4.6.3.stable"),
))
if not (build / "build.gradle").is_file():
    build.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(templates / "android_source.zip") as source:
        source.extractall(build)
    (root / "android/.build_version").write_text("4.6.3.stable\n")
    (build / ".gdignore").touch()
(build / "gradlew").chmod(0o755)
sdk = root / "builds/android-sdk"
(build / "local.properties").write_text("sdk.dir=" + str(sdk) + "\n")
for name in ("settings.gradle", "build.gradle"):
    path = build / name
    content = path.read_text()
    if "maven.aliyun.com" not in content:
        content = content.replace("        google()", """        maven { url "https://maven.aliyun.com/repository/google" }
        maven { url "https://maven.aliyun.com/repository/central" }
        maven { url "https://maven.aliyun.com/repository/gradle-plugin" }
        google()""")
        path.write_text(content)


patched_templates = root / "android/godot-vulkan-fix"
expected = {
    "debug": "69ae3fb37134f016f092d73e07b5b93916247fc4979442f1c2e9b49531128e46",
    "release": "d127fcead3a3d11015dbc7d3d07f772ca4bbd09a4ae6ef17b279de78c1021ba6",
}
for variant, digest in expected.items():
    source = patched_templates / f"godot-lib.template_{variant}.aar"
    if hashlib.sha256(source.read_bytes()).hexdigest() != digest:
        raise RuntimeError(f"Patched Godot {variant} template checksum mismatch: {source}")
    shutil.copyfile(source, build / f"libs/{variant}/{source.name}")
