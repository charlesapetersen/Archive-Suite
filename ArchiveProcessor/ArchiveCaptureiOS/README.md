# Archive Capture for iPhone

The iPhone companion to **Archive Processor**'s Live Capture: photograph each page of a document on the phone and
it arrives in the Processor on the Mac, which reads, tags and files it. The phone keeps every photo on disk until
the Mac confirms it has saved it, so a dropped connection loses nothing.

## Install through TestFlight

Requires **iOS 17 or later** and Archive Processor on an Apple silicon Mac with macOS 14 or later.
Install **TestFlight** from the App Store on your iPhone. Open your Archive Capture TestFlight
invitation, tap **Accept** if prompted, and then **Install**. TestFlight builds expire after 90 days.
The real-iPhone Wi-Fi and Drive relay checks on TestFlight are part of the prerelease acceptance pass.
[Pair with the Mac](#pair-with-the-mac) · [Suite installation](../../README.md#install) ·
[Quick Start](../../docs/QUICK_START.md#try-live-capture-with-a-phone)

## Build from source

Needs Xcode and XcodeGen (`brew install xcodegen`). The `.xcodeproj` is generated and gitignored.

```bash
cd ArchiveProcessor/ArchiveCaptureiOS
xcodegen generate
xcodebuild -scheme ArchiveCaptureiOS -destination 'generic/platform=iOS Simulator' \
  -configuration Debug -derivedDataPath ./build/DD build
```

`project.yml` builds unsigned (`CODE_SIGN_IDENTITY: "-"`), which is what the Simulator and CI need. A phone needs a
signed build, below; the signing settings go on the command line so `project.yml` stays unsigned.

## Install on your own iPhone (free Apple ID)

1. Add your Apple ID in Xcode ▸ Settings ▸ Accounts. Connect the phone by cable, unlock it and tap **Trust**.
   `xcrun devicectl list devices` should show it as connected.
2. Build signed with your personal team, under a bundle id of your own (a free team cannot use
   `com.archiveprocessor.capture.ios`):
   ```bash
   TEAM=$(defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier \
     | sed -n 's/.*teamID = \([A-Z0-9]*\);/\1/p' | head -1)
   xcodebuild -project ArchiveCaptureiOS.xcodeproj -scheme ArchiveCaptureiOS -configuration Debug \
     -destination 'generic/platform=iOS' -derivedDataPath build/device -allowProvisioningUpdates \
     PRODUCT_BUNDLE_IDENTIFIER=com.yourname.capture.ios DEVELOPMENT_TEAM="$TEAM" \
     CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development" CODE_SIGNING_REQUIRED=YES build
   ```
3. Install and open it:
   ```bash
   xcrun devicectl device install app --device "<phone name>" build/device/Build/Products/Debug-iphoneos/ArchiveCaptureiOS.app
   xcrun devicectl device process launch --device "<phone name>" com.yourname.capture.ios
   ```
   If the phone says the developer is not trusted: Settings ▸ General ▸ VPN & Device Management ▸ your Apple ID ▸
   **Trust**. If it asks for Developer Mode, turn it on under Settings ▸ Privacy & Security.

A free Apple ID's install stops opening after seven days; steps 2 and 3 reinstall it. The full guided version is
`verification/sessions/iphone-1.md`.

## Pair with the Mac

1. On the Mac, open Archive Processor's **Live Capture** tab and click **Start**. The **Pair the phone** box shows a QR code.
2. In Archive Capture, pick how the phone is connected, then tap **Scan QR code** and point the camera at it.
   Allow Local Network access when asked.
   - **Wi-Fi** — phone and Mac on the same network. Use it only on a network you trust.
   - **Cable** — connect the phone by USB, unlock it and tap **Trust** if asked.
   - **Cloud** — available when the build is configured for Google Drive. Sign in on the Mac in
     **Settings ▸ Capture** before starting Live Capture, then use the same Google account on the phone.
     Source builds get their OAuth client from `Config/DriveLocal.xcconfig`.
     [Drive setup for source builds](../ArchiveCapture/README-oauth.md)

Pairing is by QR only. **Show QR** on the Mac pairs a new phone.

## Builds for other testers

Installing on someone else's iPhone needs a paid **Apple Developer Program** membership (the owner's account; a
free Apple ID can only install on your own devices). Two routes:

- **TestFlight** (recommended): up to 10,000 testers by email or public link, no device list, builds last 90 days.
  Register the bundle id `com.archiveprocessor.capture.ios` (or your own) under your team, create the app in App
  Store Connect, then run the repeatable release script from the repo root:
  ```bash
  # Build signed .xcarchive and export .ipa (ready for xcrun altool or Xcode Organizer):
  DEVELOPMENT_TEAM=<team id> release/build-ios-archive.sh 1.0.0

  # Or upload straight to TestFlight during export:
  DEVELOPMENT_TEAM=<team id> EXPORT_DESTINATION=upload release/build-ios-archive.sh 1.0.0

  # Verify Release generic/platform=iOS compilation + bundle audit without a team:
  release/build-ios-archive.sh 1.0.0 --unsigned-check
  ```
  Optional overrides: `BUNDLE_ID`, `BUILD_NUMBER` (defaults to `git rev-list --count HEAD`, increasing on each
  commit), `EXPORT_METHOD` (`app-store-connect`, `release-testing`, `ad-hoc`, or `development`), `--archive-only`.
  `Info.plist` already declares `ITSAppUsesNonExemptEncryption = false`, all camera/photo/local-network/Bonjour usage
  keys, and `PrivacyInfo.xcprivacy` declares the `UserDefaults` required-reason API (`CA92.1`).
  External testing starts after Apple approves the build for beta testing.
- **Ad hoc**: up to 100 registered devices per year. Add each tester's UDID in the developer portal, run
  `DEVELOPMENT_TEAM=<team id> EXPORT_METHOD=release-testing release/build-ios-archive.sh 1.0.0`, and send the
  exported `.ipa` (installed through Finder or Apple Configurator).

The Cloud relay's iOS OAuth client is bound to the bundle id, so a tester build under a different bundle id needs
its own client. Wi-Fi and Cable are unaffected.
