#!/usr/bin/env python3
"""Install the universal Release helpers before Xcode signs the Processor.

Debug can copy the portable qpdf prepared by the off-screen test runner.
"""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

BUNDLER = Path(__file__).resolve().parents[2] / "packages/VisionOCRKit/Tools/bundle-libs.py"
DEBUG_QPDF = "catalogue-debug-tools"


def run(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT)


def prepare_debug_qpdf(destination):
    executable = destination / "Contents/Resources/qpdf"
    if executable.is_file() and subprocess.run([executable, "--version"], capture_output=True).returncode == 0:
        return
    if destination.exists():
        raise RuntimeError(f"the cached Debug qpdf could not run: {destination}")
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as scratch:
        candidate = Path(scratch) / "processor-tools.app"
        subprocess.run([sys.executable, str(BUNDLER), str(candidate), "qpdf"], check=True)
        resources = candidate / "Contents/Resources"
        helper = resources / "qpdf"
        for binary in sorted((resources / "lib").glob("*.dylib")) + [helper]:
            run("codesign", "--force", "--sign", "-", "--timestamp=none", str(binary))
            run("codesign", "--verify", "--strict", str(binary))
        print(run(str(helper), "--version").splitlines()[0])
        candidate.rename(destination)


def bundle():
    configuration = os.environ.get("CONFIGURATION")
    if configuration == "Debug":
        source = Path(os.environ["PROJECT_DIR"]) / "Vendor" / DEBUG_QPDF / "Contents/Resources"
        if (source / "qpdf").is_file():
            resources = Path(os.environ["TARGET_BUILD_DIR"]) / os.environ["WRAPPER_NAME"] / "Contents/Resources"
            shutil.copytree(source, resources, dirs_exist_ok=True)
        return
    if configuration != "Release":
        return
    identity = os.environ.get("EXPANDED_CODE_SIGN_IDENTITY") or os.environ.get("CODE_SIGN_IDENTITY")
    if os.environ.get("CODE_SIGNING_ALLOWED") == "NO" or not identity:
        raise RuntimeError("Release compression tools require the app's signing identity")
    app = Path(os.environ["TARGET_BUILD_DIR"]) / os.environ["WRAPPER_NAME"]
    resources = app / "Contents/Resources"
    vendor = Path(os.environ["PROJECT_DIR"]) / "Vendor/release-compression"
    recipe = Path(__file__).with_name("bootstrap-release-compression.sh")
    if not (vendor / "recipe.sh").is_file() or (vendor / "recipe.sh").read_bytes() != recipe.read_bytes():
        raise RuntimeError(f"macOS 14 Release helpers missing or stale. Run {recipe} before building.")
    for name in ("jbig2", "qpdf"):
        slices = run("lipo", "-archs", str(vendor / "bin" / name)).split()
        if set(slices) != {"arm64", "x86_64"}:
            raise RuntimeError(f"{name} requires arm64 and x86_64 slices, found {slices}. Rerun {recipe}.")
    # Retire the old Homebrew phase's outputs when rebuilding an existing app.
    for legacy in ("lib", "third-party-licences"):
        directory = resources / legacy
        if directory.is_dir():
            shutil.rmtree(directory)
    notices = resources / "ThirdParty/compression"
    shutil.copytree(vendor / "notices", notices, dirs_exist_ok=True)

    # Developer ID notarization requires hardened runtime and a secure timestamp
    # for each executable. The outer app is signed by Xcode after this phase.
    identity_names = (
        os.environ.get("EXPANDED_CODE_SIGN_IDENTITY_NAME", ""),
        os.environ.get("CODE_SIGN_IDENTITY", ""),
        identity,
    )
    developer_id = any(name.startswith("Developer ID Application") for name in identity_names)
    signing = ("--options", "runtime", "--timestamp") if developer_id else ("--timestamp=none",)
    for name in ("jbig2", "qpdf"):
        binary = resources / name
        shutil.copy2(vendor / "bin" / name, binary)
        print(run("codesign", "--force", "--sign", identity, *signing, str(binary)), end="")
        run("codesign", "--verify", "--strict", str(binary))
    print("Bundled and signed the universal macOS 14 jbig2 and qpdf helpers.")


if __name__ == "__main__":
    try:
        if len(sys.argv) == 3 and sys.argv[1] == "--prepare-debug-qpdf":
            prepare_debug_qpdf(Path(sys.argv[2]))
        elif len(sys.argv) == 1:
            bundle()
        else:
            raise RuntimeError("expected --prepare-debug-qpdf <directory> or a build-phase invocation")
    except (KeyError, OSError, RuntimeError, subprocess.CalledProcessError) as error:
        print(f"error: compression tools: {error}", file=sys.stderr)
        if isinstance(error, subprocess.CalledProcessError) and error.output:
            print(error.output, file=sys.stderr)
        sys.exit(1)
