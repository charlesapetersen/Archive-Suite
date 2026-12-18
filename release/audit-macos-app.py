#!/usr/bin/env python3
"""Audit the signed macOS app before release packaging."""

from pathlib import Path
import argparse
import hashlib
import json
import plistlib
import re
import subprocess
import sys
import tarfile
import zipfile


MINIMUM = (14, 0, 0)
SYSTEM_PATHS = ("/System/Library/", "/usr/lib/")
LIBUSB_SOURCE = "libusb-1.0.30.tar.bz2"
LIBUSB_SHA256 = "fea36f34f9156400209595e300840767ab1a385ede1dc7ee893015aea9c6dbaf"
NOTICES = {
    "ArchiveProcessor": (
        "ThirdParty/PDFium-LICENSE.txt",
        "ThirdParty/PPLCNetDocOri-LICENSE.txt",
        "ThirdParty/libusb/COPYING",
        "ThirdParty/libusb/NOTICE.txt",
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


def audit_binary(binary, app, executable, archive=False, universal_archive=False):
    label = binary.name if archive else str(binary.relative_to(app))
    slices = run("lipo", "-archs", binary).split()
    compression_helper = not archive and app.stem == "ArchiveProcessor" and label in (
        "Contents/Resources/jbig2", "Contents/Resources/qpdf"
    )
    if universal_archive:
        architectures = ["arm64", "x86_64"]
        require(set(slices) == set(architectures), f"{label} requires {architectures}, found {slices}")
    elif archive:
        require("arm64" in slices, f"{label} has no arm64 slice: {slices}")
        architectures = ["arm64"]
    else:
        architectures = ["arm64", "x86_64"] if compression_helper else ["arm64"]
        require(set(slices) == set(architectures), f"{label} requires {architectures}, found {slices}")

    for architecture in architectures:
        audit_slice(binary, app, executable, archive, architecture, f"{label} ({architecture})",
                    system_only=compression_helper, exact_minimum=universal_archive)


def audit_slice(binary, app, executable, archive, architecture, label, *, system_only, exact_minimum):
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
    if exact_minimum:
        require(max(map(version, minimums)) == MINIMUM, f"{label} must target macOS 14.0")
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
            if app.stem == "ArchiveProcessor":
                require(not Path(dependency).name.startswith("libusb"),
                        f"{label} uses dynamic libusb: {dependency}")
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


def sha256(stream):
    digest = hashlib.sha256()
    for data in iter(lambda: stream.read(1024 * 1024), b""):
        digest.update(data)
    return digest.hexdigest()


def audit_libusb(app, executable, library, source):
    audit_binary(library, app, executable, archive=True, universal_archive=True)
    with source.open("rb") as stream:
        require(sha256(stream) == LIBUSB_SHA256, f"{source} does not match pinned libusb SHA-256")
    notices = app / "Contents/Resources/ThirdParty/libusb"
    with tarfile.open(source, "r:bz2") as upstream:
        license_member = upstream.getmember("libusb-1.0.30/COPYING")
        require(license_member.isfile(), f"invalid libusb license in {source}")
        with upstream.extractfile(license_member) as license_stream:
            require((notices / "COPYING").read_bytes() == license_stream.read(),
                    "signed libusb COPYING differs from upstream 1.0.30")
    notice = (notices / "NOTICE.txt").read_text(encoding="utf-8")
    for label in ("libusb", "1.0.30", "LGPL", "libusb Relink Kit.zip"):
        require(label in notice, f"signed libusb notice is missing {label}")

    symbols = run("nm", "-arch", "arm64", "-gU", executable)
    require(re.search(r"\bT _libusb_init$", symbols, re.M), "Processor is missing static libusb symbols")
    runtime = run("codesign", "-dvv", app)
    require(re.search(r"flags=0x[0-9a-f]+\([^)]*\bruntime\b", runtime),
            "signed Processor is missing the hardened runtime flag")
    signed = subprocess.check_output(("codesign", "-d", "--entitlements", "-", "--xml", app),
                                     stderr=subprocess.PIPE)
    expected = {"com.apple.security.network.client": True,
                # LocalModelStorage reopens the user's chosen model folder on later launches.
                "com.apple.security.files.bookmarks.app-scope": True,
                "com.apple.security.files.user-selected.read-write": True}
    require(plistlib.loads(signed) == expected, "signed Processor entitlements differ from the release profile")
    print("  libusb 1.0.30 static linkage, pinned license and signed Processor release profile verified")


def audit_relink_kit(kit, executable, info):
    with zipfile.ZipFile(kit) as bundle:
        for name in ("README.md", "ArchiveProcessor-relink-inputs.zip", LIBUSB_SOURCE, "relink-check.json"):
            require(bundle.namelist().count(name) == 1 and bundle.getinfo(name).file_size > 0,
                    f"libusb relink kit requires exactly one nonempty {name}")
        with bundle.open(LIBUSB_SOURCE) as stream:
            require(sha256(stream) == LIBUSB_SHA256, "relink kit libusb source differs from pinned source")
        with bundle.open("ArchiveProcessor-relink-inputs.zip") as stream:
            inputs_digest = sha256(stream)
        with bundle.open("ArchiveProcessor-relink-inputs.zip") as stream, zipfile.ZipFile(stream) as inputs:
            for name in ("LICENSE", "ArchiveProcessor/macOS/project.yml",
                         "ArchiveProcessor/scripts/bootstrap-libusb.sh"):
                require(name in inputs.namelist() and inputs.getinfo(name).file_size > 0,
                        f"libusb relink kit source inputs are missing {name}")
        with executable.open("rb") as stream:
            binary_digest = sha256(stream)
        check = json.loads(bundle.read("relink-check.json"))
        require(isinstance(check, dict), "relink check must be a JSON object")
        for field, value in (("version", info["CFBundleShortVersionString"]),
                             ("git_sha", info["ArchiveGitSHA"]), ("processor_sha256", binary_digest),
                             ("inputs_sha256", inputs_digest)):
            require(check.get(field) == value, f"relink check does not match this release: {field}")
        for field in ("toolchain", "modified_libusb_marker", "clean_machine_result"):
            value = check.get(field)
            require(isinstance(value, str) and value.strip(), f"relink check is missing {field}")
        modified_digest = check.get("modified_processor_sha256")
        require(isinstance(modified_digest, str) and re.fullmatch(r"[0-9a-f]{64}", modified_digest)
                and modified_digest != binary_digest, "relink check needs the modified Processor's distinct SHA-256")
        require(bundle.testzip() is None, "libusb relink kit is damaged")
    print("  libusb relink kit and recorded clean-machine relink match this signed release")


def audit_app(app, archives, libusb_library=None, libusb_source=None, libusb_relink_kit=None):
    contents = app / "Contents"
    with (contents / "Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    require(version(info["LSMinimumSystemVersion"]) == MINIMUM,
            "Info.plist must require macOS 14.0")
    executable = contents / "MacOS" / info["CFBundleExecutable"]
    required = {executable}
    resources = contents / "Resources"
    if app.stem == "ArchiveProcessor":
        required.update(resources / name for name in ("jbig2", "qpdf", "visionocr-recognise"))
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
    if app.stem == "ArchiveProcessor":
        require(libusb_library and libusb_source, "Processor audit requires the pinned libusb library and source")
        audit_libusb(app, executable, libusb_library, libusb_source)
        if libusb_relink_kit:
            audit_relink_kit(libusb_relink_kit, executable, info)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("archives", type=Path, nargs="*")
    parser.add_argument("--libusb-library", type=Path)
    parser.add_argument("--libusb-source", type=Path)
    parser.add_argument("--libusb-relink-kit", type=Path)
    args = parser.parse_args()
    try:
        audit_app(args.app.resolve(), [archive.resolve() for archive in args.archives],
                  args.libusb_library, args.libusb_source, args.libusb_relink_kit)
    except (KeyError, OSError, ValueError, subprocess.CalledProcessError, tarfile.TarError,
            zipfile.BadZipFile, plistlib.InvalidFileException) as error:
        sys.exit(f"✗ macOS release audit: {error}")
