# Archive Capture for Android

The phone companion to **Archive Processor**'s Live Capture: photograph each page of a document on the phone and
it arrives in the Processor on the Mac, which reads, tags and files it. The phone keeps every photo on disk until
the Mac confirms it has saved it, so a dropped connection loses nothing.

## Install the signed APK

Requires **Android 8.0 or later** and Archive Processor on an Apple silicon Mac with macOS 14 or
later. Open the signed Archive Capture APK shared with your beta invitation or attached to the
public suite release. Android may ask you to allow installs from the app that opened the APK.
After installation, open Archive Capture and allow camera access.
[Pair with the Mac](#pair-with-the-mac) · [Suite downloads](../../README.md#install) ·
[Quick Start](../../docs/QUICK_START.md#try-live-capture-with-a-phone)

## Build from source

Needs JDK 21 and the Android SDK (`ANDROID_HOME`, or `sdk.dir` in `local.properties`). No device is needed to build
or to run the unit tests.

```bash
cd ArchiveProcessor/ArchiveCapture
./gradlew assembleDebug testDebugUnitTest      # add --offline once the dependencies are cached
```

The debug APK is `app/build/outputs/apk/debug/app-debug.apk`. A first release build fetches the lint tooling, so
run it online once.

## Install a debug build over USB

1. On the phone: Settings ▸ About phone ▸ tap **Build number** seven times, then Settings ▸ System ▸ Developer
   options ▸ turn on **USB debugging**.
2. Connect it by cable, accept the "Allow USB debugging?" prompt, and check `adb devices` lists it.
3. `adb install -r app/build/outputs/apk/debug/app-debug.apk`

Without a cable, copy the APK to the phone and open it; Android asks once to allow installs from that app.

## Pair with the Mac

1. On the Mac, open Archive Processor's **Live Capture** tab and click **Start**. The **Pair the phone** box shows a QR code.
2. In Archive Capture, choose how the phone is connected, then point the camera at the QR code:
   - **Wired (USB cable)** — choose this on a supported USB accessory phone, use a data cable, and allow USB
     access if the Mac or Android asks. Scan the QR the first time. The phone can take photos while unplugged and
     sends the saved queue after reconnecting. Physical USB compatibility is tracked in the
     [wired smoke check](../../execution-plans/items/W52.capture-android-aoa-smoke.md).
   - **Wired with USB debugging** — choose this if you already use Android platform-tools and USB debugging.
     The Processor keeps `adb reverse` in place. Saved debugging pairings still reconnect the same way.
     Replug if switching requires Android to leave accessory mode.
   - **Wi-Fi (same network)** — phone and Mac on one network (port 48627). Use it only on a network you trust.
   - **Cloud (Google Drive)** — for networks that block direct connections. In **Settings ▸ Capture**,
     sign in to Drive on the Mac before starting Live Capture. Sign in with the same Google account
     on the phone. A source build needs its own [Drive setup](README-oauth.md).

Pairing is by QR only. **Show QR** on the Mac pairs a new phone.

## Release builds for testers

Build the APK from the suite root. Pass the suite release version, such as `1.0.0` or `1.0.0-beta.1`,
and the next Android version code. Android uses the signing certificate to decide whether an APK can update
an installed app, and uses the integer version code to order updates. Set `ANDROID_HOME` if your SDK is
outside the default Homebrew location. The script uses SDK Build-Tools 36.0.0.

1. Create the release keystore once, outside the repository. If testers already have a release-signed build, use
   its existing keystore and alias.
   ```bash
   keytool -genkeypair -keystore ~/archive-capture-release.p12 -storetype PKCS12 \
     -alias archive-capture -keyalg RSA -keysize 2048 -validity 10000
   ```
2. Back up the keystore in two access-controlled locations, including one off this Mac. Save the alias and
   passwords in a password manager with a recovery copy. Record the certificate fingerprints from
   `keytool -list -v -keystore ~/archive-capture-release.p12 -alias archive-capture` and verify a restored copy
   reports the same fingerprints before distributing the first build. Losing the key prevents in-place updates
   for these sideloaded installs.
3. In Keychain Access, add two password items with names `ArchiveCapture.Android.Store` and
   `ArchiveCapture.Android.Key`, both with the alias as the account. Use the same password for both with PKCS12.
   For automation, the script also accepts `ARCHIVE_ANDROID_STORE_PASSWORD` and `ARCHIVE_ANDROID_KEY_PASSWORD`
   as environment variables injected by a password manager. Keep credentials out of command history and Git.
   ```bash
   export ARCHIVE_ANDROID_KEYSTORE="$HOME/archive-capture-release.p12"
   export ARCHIVE_ANDROID_KEY_ALIAS=archive-capture
   release/build-android-apk.sh 1.0.0 1
   ```
4. The script verifies the signature, package, version and non-debuggable manifest, then writes
   `/tmp/ArchiveCapture-1.0.0.apk`. Share that APK with the [signed install instructions](#install-the-signed-apk).
   Keep the same package and signing key and increase the version code for every distributed update, even when the visible
   version name stays the same. Use the same signed build when testing Google Drive.

Run the emulator checks before handing the build to testers.
[Signed APK emulator checks](../scripts/E2E-PHONE-MAC.md#signed-android-release-apk)

Direct Gradle builds still accept the gitignored `keystore.properties` next to `local.properties` with fields
`storeFile`, `storePassword`, `keyAlias`, and `keyPassword`. Without signing configuration, direct
`assembleRelease` writes an unsigned APK.

**Drive relay and the release key.** Register the signed APK certificate's SHA-1 with the Android OAuth client
for `com.archiveprocessor.capture` and put that client's ID in the build's gitignored `local.properties`.
[Google OAuth setup for Cloud sign-in](README-oauth.md)

For a larger group, Google Play's internal testing track takes the same signed build (an `assembleBundleRelease`
AAB) and needs a Play Console account.
