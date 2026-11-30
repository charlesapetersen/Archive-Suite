#!/usr/bin/env python3
"""Audit the signed macOS app before release packaging."""

from pathlib import Path
import plistlib
import re
import subprocess
import sys


MINIMUM = (14, 0, 0)
SYSTEM_PATHS = ("/System/Library/", "/usr/lib/")
NOTICES = {
    "ArchiveProcessor": (
        "ThirdParty/PDFium-LICENSE.txt",
        "ThirdParty/PPLCNetDocOri-LICENSE.txt",
        "ThirdParty/compression/jbig2enc-COPYING",
        "ThirdParty/compression/jbig2enc-PATENTS",
        "ThirdParty/compression/leptonica-leptonica-license.txt",
        "ThirdParty/compression/libpng-LICENSE",
        "ThirdParty/compression/libjpeg-turbo-LICENSE.md",
        "ThirdParty/compression/libjpeg-turbo-README.ijg",
        "ThirdParty/compression/qpdf-LICENSE.txt",
        "ThirdParty/compression/qpdf-NOTICE.md",
        "VisionOCRKit_VisionOCRKit.bundle/Contents/Resources/newspaper-ocr-LICENSE",
        "VisionOCRKit_VisionOCRKit.bundle/Contents/Resources/mac-ocr-LICENSE",
    ),
    "ArchiveReader": (),
    "ArchiveNotes": ("ThirdParty/Swift-CMark-COPYING.txt",),
}


def run(*args):
    return subprocess.check_output(args, encoding="utf-8", errors="replace", stderr=subprocess.STDOUT)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def version(value):
    return tuple(int(part) for part in (value + ".0.0").split(".")[:3])


def audit_binary(binary, app, executable, archive=False):
    label = binary.name if archive else str(binary.relative_to(app))
    slices = run("lipo", "-archs", binary).split()
    compression_helper = not archive and app.stem == "ArchiveProcessor" and label in (
        "Contents/Resources/jbig2", "Contents/Resources/qpdf"
    )
    if archive:
        require("arm64" in slices, f"{label} has no arm64 slice: {slices}")
        architectures = ["arm64"]
    else:
        architectures = ["arm64", "x86_64"] if compression_helper else ["arm64"]
        require(set(slices) == set(architectures), f"{label} requires {architectures}, found {slices}")

    for architecture in architectures:
        audit_slice(binary, app, executable, archive, architecture, f"{label} ({architecture})",
                    system_only=compression_helper)


def audit_slice(binary, app, executable, archive, architecture, label, *, system_only):
    load_commands = run("otool", "-arch", architecture, "-l", binary)
    load_paths = re.findall(r"^\s*(?:name|path) (.+?) \(offset \d+\)$", load_commands, re.M)
    for path in load_paths:
        require(not path.startswith(("/opt/homebrew/", "/usr/local/")),
                f"{label} uses a build-machine path: {path}")
    platforms = re.findall(r"^\s*platform (\S+)", load_commands, re.M)
    require(all(platform.lower() in ("1", "macos") for platform in platforms),
            f"{label} contains non-macOS code: {platforms}")
    minimums = re.findall(r"^\s*minos (\S+)", load_commands, re.M)
    minimums += re.findall(r"cmd LC_VERSION_MIN_MACOSX\s+cmdsize \d+\s+version (\S+)",
                          load_commands)
    require(minimums and all(version(value) <= MINIMUM for value in minimums),
            f"{label} needs macOS {', '.join(sorted(set(minimums))) or 'unknown'} (limit 14.0)")
    if not archive:
        def local_path(encoded):
            for prefix, parent in (("@loader_path", binary.parent),
                                   ("@executable_path", executable.parent)):
                if encoded == prefix or encoded.startswith(prefix + "/"):
                    target = (parent / encoded[len(prefix) + 1:]).resolve()
                    require(target.is_relative_to(app), f"{label} escapes the app: {encoded}")
                    return target
            return None

        rpaths = re.findall(r"cmd LC_RPATH\s+cmdsize \d+\s+path (.+?) \(offset \d+\)",
                           load_commands)
        for path in rpaths:
            require(path.startswith(SYSTEM_PATHS) or local_path(path) is not None,
                    f"{label} has an external runpath: {path}")
        install_id = re.search(r"cmd LC_ID_DYLIB\s+cmdsize \d+\s+name (.+?) \(offset \d+\)",
                               load_commands)
        dylibs = run("otool", "-arch", architecture, "-L", binary).splitlines()[1:]
        for line in dylibs:
            dependency = line.strip().split(" (compatibility version", 1)[0]
            # otool -L includes the dylib's install ID, which is not a load.
            if dependency.startswith(SYSTEM_PATHS) or (install_id and dependency == install_id[1]):
                continue
            require(not system_only, f"{label} depends on a non-system library: {dependency}")
            target = local_path(dependency)
            if dependency.startswith("@rpath/"):
                suffix = dependency.removeprefix("@rpath/")
                # Swift runtime libraries live in the system dyld shared cache
                # and may not exist as loose files in /usr/lib/swift.
                if "/usr/lib/swift" in rpaths and re.fullmatch(r"libswift\w+\.dylib", suffix):
                    continue
                target = next((candidate for path in rpaths
                               if (base := local_path(path)) is not None
                               and (candidate := (base / suffix).resolve()).is_relative_to(app)
                               and candidate.is_file()), None)
            require(target is not None and target.is_file(),
                    f"{label} has an unresolved or external dependency: {dependency}")
    print(f"  {label}  min macOS {max(minimums, key=version)}")


def audit_app(app, archives):
    contents = app / "Contents"
    with (contents / "Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    require(version(info["LSMinimumSystemVersion"]) == MINIMUM,
            "Info.plist must require macOS 14.0")
    executable = contents / "MacOS" / info["CFBundleExecutable"]
    required = {executable}
    resources = contents / "Resources"
    if app.stem == "ArchiveProcessor":
        required.update(resources / name for name in ("jbig2", "qpdf"))
    for notice in ("ThirdParty/README.txt", *NOTICES[app.stem]):
        path = resources / notice
        require(path.is_file() and path.stat().st_size > 0, f"missing notice: {notice}")

    print(f"▸ Auditing {app.name}")
    for candidate in sorted(contents.rglob("*")):
        if candidate.is_file() and "Mach-O" in run("file", "-b", candidate):
            require(candidate.resolve().is_relative_to(app), f"binary points outside app: {candidate}")
            audit_binary(candidate, app, executable)
            required.discard(candidate)
    require(not required, f"missing Mach-O: {', '.join(str(path) for path in sorted(required))}")
    for archive in archives:
        audit_binary(archive, app, executable, archive=True)


if __name__ == "__main__":
    try:
        app, *archives = sys.argv[1:]
        audit_app(Path(app).resolve(), [Path(archive).resolve() for archive in archives])
    except (KeyError, OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"✗ macOS release audit: {error}")
