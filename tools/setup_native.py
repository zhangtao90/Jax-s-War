"""Fetch pinned public native build dependencies into an ignored local directory."""
import json
import os
import pathlib
import subprocess
import sys
import venv

root = pathlib.Path(__file__).resolve().parents[1]
config = json.loads((root / "dependencies.json").read_text())
work = pathlib.Path(os.environ.get("SWAN_TOOLCHAIN_DIR", str(root / ".toolchain"))).resolve()
work.mkdir(parents=True, exist_ok=True)
(work / ".gdignore").touch()

def run(*args, **kwargs):
    subprocess.run(args, check=True, **kwargs)

for key, directory in (("godot_cpp", "godot-cpp-10.0"), ("openxr_sdk", "openxr-sdk-1.1.63")):
    spec = config[key]
    destination = work / "vendor" / directory
    if not destination.exists():
        destination.parent.mkdir(parents=True, exist_ok=True)
        run("git", "clone", "--depth", "1", "--branch", spec["tag"], spec["url"], str(destination))
    commit = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=destination, text=True).strip()
    dirty = subprocess.check_output(["git", "status", "--porcelain", "--untracked-files=no"], cwd=destination, text=True)
    if commit != spec["commit"] or dirty:
        raise SystemExit(f"Expected clean {key} at {spec['commit']}; inspect {destination}")
    print(f"{key}: {commit}", flush=True)

python = work / "venv/bin/python"
if not python.is_file():
    venv.EnvBuilder(with_pip=True).create(work / "venv")
run(str(python), "-m", "pip", "install", f"scons=={config['scons']}")
print(f"Native dependencies ready: {work}")
print("Set JAVA_HOME, ANDROID_HOME and GODOT_BIN before building Android.")
