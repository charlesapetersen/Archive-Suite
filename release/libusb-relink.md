# Relink Archive Processor with libusb

Archive Processor statically links libusb 1.0.30 under LGPL-2.1-or-later. The signed app carries the upstream
license and notice in `Contents/Resources/ThirdParty/libusb/` (`COPYING`, `NOTICE.txt`). Each release offers
`libusb Relink Kit.zip` on the same release page as the DMG; the DMG itself holds only the apps and Agent Tools
(owner, 2026-12-09). You may modify and relink for your own use and reverse
engineer the combined work to debug your modifications under the applicable licenses.

## Build a modified app from the kit

Unzip `libusb Relink Kit.zip` and follow its `README.md` to prepare the included build inputs with the recorded
Xcode and XcodeGen versions. Unpack the libusb source tarball and make your changes to that copy. Build a static
arm64 library using the SDK and deployment target from `ArchiveProcessor/scripts/bootstrap-libusb.sh` in the
inputs. This is the part of that recipe that builds one slice after source verification.

In your copy of `ArchiveProcessor/macOS/project.yml`, replace the libusb archive path in `OTHER_LDFLAGS` with
your modified library's absolute path. Keep the pinned bootstrap to supply the headers and bundled license.
If you changed the public libusb headers, also update the header search path to your matching headers. Run
`xcodegen generate` in `ArchiveProcessor/macOS` and build the app with local signing.

```bash
xcodebuild -scheme ArchiveProcessor -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath ./build/relink \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual build
codesign --verify --deep --strict ./build/relink/Build/Products/Release/ArchiveProcessor.app
```

The `-` identity signs the modified app locally with an ad hoc signature. The build keeps Hardened Runtime and
the app's Release entitlements.

## Prepare the kit for a release

Build and audit the signed Release apps first with `release/build-suite-dmg.sh <version> --audit-only`. The
release archive has four root entries.

| Entry | Contents |
| --- | --- |
| `README.md` | Exact versions and steps for preparing the build inputs and relinking on a clean Mac, including local signing and the applicable terms for modification and debugging. |
| `libusb-1.0.30.tar.bz2` | The pinned, upstream corresponding libusb source. Include any release patches and build steps with the build inputs. |
| `ArchiveProcessor-relink-inputs.zip` | The exact corresponding Processor source and required build inputs, including the project, app and package source, licensing, build scripts, resources, and dependencies or their pinned, accessible sources. The first build must work on a Mac without the release machine's caches or keys. |
| `relink-check.json` | The matching release and a record of a clean-machine build and relink. |

On a clean Mac, follow the kit instructions, add a distinctive marker to libusb, relink, and locally sign the
resulting app. Confirm that the marker is present in the executable and the app launches. Record `version` and
`git_sha` from the signed app's `CFBundleShortVersionString` and `ArchiveGitSHA`, `processor_sha256` from that
signed app's executable, and `inputs_sha256` from the inputs ZIP. Record `toolchain`, `modified_libusb_marker`,
`modified_processor_sha256` and `clean_machine_result` from the clean-machine run.

Set `LIBUSB_RELINK_KIT` to the kit ZIP and package with `release/build-suite-dmg.sh <version> --no-build`.
The script verifies the kit and recorded relink against the signed Processor already built, checks that the
packaged DMG holds only the three apps, the Applications shortcut and Agent Tools, and writes the verified kit
beside the DMG as `/tmp/libusb Relink Kit.zip`. Upload that file to the same release page as the DMG and name it
in the release notes.
