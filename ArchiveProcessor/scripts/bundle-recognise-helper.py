#!/usr/bin/env python3
"""Install VisionOCRKit's recognition helper before Xcode signs the Processor (W52.proc-pdf-helper-bundle).

`Recogniser.helperPath()` looks for `visionocr-recognise` in `Contents/Resources/` (`Runner.bundledTool`), and a
multi-file built-in Vision batch runs its pages there, one process per file. The helper is compiled with `swiftc`
from `packages/VisionOCRKit/helper-sources.txt`, the list `build.sh` and `run_tests.sh` read, so the app and the
helper recognise with one implementation. The compile takes about a minute, so the result is cached under
`$OBJROOT` keyed by the sources' bytes, the compiler, the SDK, the deployment target, the flags and the
architectures, and an unchanged build only copies and signs it. Debug builds the active architecture; Release
builds `ARCHS` (arm64).

The helper is signed with the app's identity and no entitlements, so neither configuration gives it
`get-task-allow` or `disable-library-validation`. A Developer ID identity adds hardened runtime and a secure
timestamp, as `bundle-compression-tools.py` does for `jbig2` and `qpdf`.
"""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

NAME = "visionocr-recognise"
KIT = Path(__file__).resolve().parents[2] / "packages/VisionOCRKit"
DEPLOYMENT = "14.0"
DEBUG_ENTITLEMENTS = ("com.apple.security.get-task-allow", "com.apple.security.cs.disable-library-validation")


def run(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT)


def sources():
    listed = [line.strip() for line in (KIT / "helper-sources.txt").read_text().splitlines() if line.strip()]
    paths = [KIT / line for line in listed]
    missing = [str(path) for path in paths if not path.is_file()]
    if not paths or missing:
        raise RuntimeError(f"helper sources missing: {missing or 'empty list'}")
    return paths


def cache_key(paths, archs, flags):
    """Length-prefixed, so no two different inputs hash alike."""
    digest = hashlib.sha256()

    def field(data):
        digest.update(len(data).to_bytes(8, "big"))
        digest.update(data)

    for text in (run("xcrun", "swiftc", "--version"), run("xcrun", "--show-sdk-path"),
                 run("xcrun", "--show-sdk-version"), DEPLOYMENT, *archs, "--", *flags):
        field(text.encode())
    for path in paths:
        field(path.relative_to(KIT).as_posix().encode())
        field(path.read_bytes())
    return digest.hexdigest()[:20]


def compile_helper(paths, archs, flags, scratch):
    slices = []
    for arch in archs:
        output = Path(scratch) / f"{NAME}.{arch}"
        subprocess.run(["xcrun", "swiftc", *flags, "-target", f"{arch}-apple-macos{DEPLOYMENT}",
                        "-o", str(output), *map(str, paths)], check=True)
        slices.append(str(output))
    built = Path(scratch) / NAME
    if len(slices) == 1:
        os.rename(slices[0], built)
    else:
        run("lipo", "-create", *slices, "-output", str(built))
    return built


def cached_helper(paths, archs, flags):
    """The compiled helper for these inputs, compiling it only when the cache has none."""
    root = Path(os.environ["OBJROOT"]) / "visionocr-recognise-cache"
    key = cache_key(paths, archs, flags)
    cached = root / key / NAME
    if cached.is_file():
        return cached
    print(f"Compiling {NAME} ({' '.join(archs)}); later builds reuse {cached.parent}")
    root.mkdir(parents=True, exist_ok=True)
    scratch = Path(tempfile.mkdtemp(dir=root, prefix="compile-"))
    try:
        built = compile_helper(paths, archs, flags, scratch)
    except BaseException:
        shutil.rmtree(scratch, ignore_errors=True)
        raise
    # A source edited during the compile would file a binary under a key it was not built from.
    if cache_key(paths, archs, flags) != key:
        print(f"{NAME}'s sources changed while compiling; this build uses the result uncached")
        return built
    cached.parent.mkdir(exist_ok=True)
    os.replace(built, cached)
    shutil.rmtree(scratch, ignore_errors=True)
    return cached


def verify(binary, archs):
    run("codesign", "--verify", "--all-architectures", "--strict", str(binary))
    found = run("lipo", "-archs", str(binary)).split()
    if set(found) != set(archs):
        raise RuntimeError(f"{NAME} has slices {found}, expected {archs}")
    entitlements = run("codesign", "-d", "--entitlements", "-", "--xml", str(binary))
    for bad in DEBUG_ENTITLEMENTS:
        if bad in entitlements:
            raise RuntimeError(f"{NAME} carries the debug entitlement {bad}")
    # Runner.bundledTool needs an executable file with the running Mac's slice; --version proves both.
    if os.uname().machine in archs:
        print(run(str(binary), "--version").strip())


def bundle():
    configuration = os.environ.get("CONFIGURATION")
    if configuration not in ("Debug", "Release"):
        raise RuntimeError(f"unknown configuration {configuration!r}; the helper is built for Debug and Release")
    identity = os.environ.get("EXPANDED_CODE_SIGN_IDENTITY") or os.environ.get("CODE_SIGN_IDENTITY")
    identity_names = (
        os.environ.get("EXPANDED_CODE_SIGN_IDENTITY_NAME", ""),
        os.environ.get("CODE_SIGN_IDENTITY", ""),
        identity or "",
    )
    if os.environ.get("CODE_SIGNING_ALLOWED") == "NO" or not identity:
        if configuration == "Release":
            raise RuntimeError(f"the Release {NAME} requires the app's signing identity")
        # An unsigned Debug build: an ad-hoc signature still lets the helper run on Apple silicon. (The
        # off-screen VM passes CODE_SIGN_IDENTITY=-, which takes the ordinary path below.)
        identity, identity_names = "-", ()
    developer_id = any(name.startswith("Developer ID Application") for name in identity_names)
    signing = ("--options", "runtime", "--timestamp") if developer_id else ("--timestamp=none",)

    archs = os.environ.get("ARCHS", "").split() or [os.uname().machine]
    helper = cached_helper(sources(), archs, ["-O"])

    # Signed and verified beside its destination, then renamed over it: a failure leaves no unsigned helper in
    # the app, and a running helper keeps its own inode.
    resources = Path(os.environ["TARGET_BUILD_DIR"]) / os.environ["WRAPPER_NAME"] / "Contents/Resources"
    resources.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=resources, prefix=".helper-") as scratch:
        staged = Path(scratch) / NAME
        shutil.copy2(helper, staged)
        print(run("codesign", "--force", "--sign", identity, *signing, str(staged)), end="")
        verify(staged, archs)
        os.replace(staged, resources / NAME)
    print(f"Bundled and signed {NAME} for {' '.join(archs)}.")


if __name__ == "__main__":
    try:
        bundle()
    except (KeyError, OSError, RuntimeError, subprocess.CalledProcessError) as error:
        print(f"error: recognition helper: {error}", file=sys.stderr)
        if isinstance(error, subprocess.CalledProcessError) and error.output:
            print(error.output, file=sys.stderr)
        sys.exit(1)
