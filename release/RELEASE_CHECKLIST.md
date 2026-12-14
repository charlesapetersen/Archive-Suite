# Archive Suite 1.0 release checklist

The owner runs the signing, account, hardware and publication steps. Start with the private
`1.0.0-beta.1` build for `W40.h3`, use `1.0.0-rc.1`, `1.0.0-rc.2`, and so on for fixes during Closed
Beta, then build Public `1.0.0` after `W40.h4` acceptance. Use this checklist for each build.
[Release readiness plan](../execution-plans/v1-release-readiness.md) ·
[Tag plan](TAG_PLAN.md)

## 1. Freeze the release input

- [ ] For Beta 1, confirm `W40.h2` journey rechecks, `W49.proc-pdfium-notices`, the 1.0 queue and the
  remaining evidence in the [RC verification matrix](../verification/evidence/core/W50.rc-reverify.md)
  have been reconciled. Record the current and older macOS clean-machine smoke results, the
  two-family sign-off, and any owner-device work due after the build. Repeat affected checks for
  later candidates and the final build.
- [ ] Select one clean, reviewed git commit for all builds. Record its full SHA, suite version,
  Mac build number, Android version code, iPhone build number, build tools and expected signer
  fingerprints in the private release record. Verify `git status --short` is empty and scan the
  outgoing commits with the installed secrets guard before pushing anything. Keep credentials,
  exports, private reviews and release staging outside the checkout.
- [x] Prepare Apple Developer Program membership (`278GUHN39A`), `Developer ID Application: Charles Petersen (278GUHN39A)` (Mac), `Apple Distribution: Charles Petersen (278GUHN39A)` (iPhone), the matching App Store Connect app (**Archive Capture**, Apple ID `6846943969`, `com.archivelabapp.capture.ios`), and `notarytool` Keychain profile `archive-lab-notary` *(completed and validated 2026-12-13)*. Keep the Mac
  identity and iPhone identity distinct. In Keychain Access confirm the Developer ID certificate has
  its private key. Store and test the notary credentials interactively.

  ```bash
  security find-identity -v -p codesigning
  xcrun notarytool store-credentials "$NOTARY_PROFILE"
  xcrun notarytool history --keychain-profile "$NOTARY_PROFILE"
  ```

  Set `NOTARY_PROFILE` to the Keychain profile name first. Use the owner’s existing credentials
  when prompted. [Apple notarization instructions](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)

## 2. Prepare Agent Tools signing

- [ ] Install the pinned packager on the build Mac with
  `npm install -g @anthropic-ai/mcpb@2.1.2`. Check `mcpb --version`. The DMG builder runs
  [build-agent-tools.sh](build-agent-tools.sh) for both audits and packaging. It builds the
  universal `archivelab` command, signs it with the Mac app identity, signs
  `ArchiveLab.mcpb` using a separate PEM certificate and key, and includes the Skill and notices.
- [ ] **Closed Beta:** use the existing local self-signed certificate and PEM key from
  [the local signing setup](../ops/setup-signing-cert.sh) for the extension. Use Developer ID
  for the CLI, all three Mac apps and the DMG. In the release shell set the two paths below and
  clear the chain variables. Tell invited testers their extension manager may decline the
  self-signed bundle. Offer the CLI from the separate Agent Tools ZIP if needed. Keep the installed client’s
  trust policy in place.

  ```bash
  export MCPB_SIGN_CERT="$HOME/.local/share/archive-suite-signing/cert.pem"
  export MCPB_SIGN_KEY="$HOME/.local/share/archive-suite-signing/key.pem"
  unset MCPB_SIGN_INTERMEDIATE MCPB_SIGN_CA_BUNDLE
  ```

- [ ] **Public 1.0:** in Keychain Access, under **My Certificates**, export the exact Developer ID
  Application identity with its private key as a password-protected `identity.p12` into an
  owner-only temporary directory. Set `pem_dir` to that directory, created with
  `pem_dir="$(mktemp -d)"` in a private local location. In the release shell, with tracing off,
  extract the certificate and key. OpenSSL prompts for the export password.

  ```bash
  umask 077
  /usr/bin/openssl pkcs12 -in "$pem_dir/identity.p12" -clcerts -nokeys -out "$pem_dir/leaf.pem"
  /usr/bin/openssl pkcs12 -in "$pem_dir/identity.p12" -nocerts -nodes -out "$pem_dir/key.pem"
  export MCPB_SIGN_CERT="$pem_dir/leaf.pem" MCPB_SIGN_KEY="$pem_dir/key.pem"
  export MCPB_SIGN_INTERMEDIATE="$pem_dir/developer-id-intermediate.pem"
  export MCPB_SIGN_CA_BUNDLE="$pem_dir/apple-root.pem"
  ```

  Get the issuing Developer ID intermediate and its root from [Apple PKI](https://www.apple.com/certificateauthority/).
  Read the leaf issuer to choose the correct intermediate, normally Developer ID G2 for a newly
  issued identity. Convert DER downloads with `openssl x509 -inform DER -in INPUT.cer -out OUTPUT.pem`.
  Compare the leaf’s SHA-1 fingerprint to the selected Keychain code-signing identity and check the
  signing policy and chain before building.

  ```bash
  /usr/bin/openssl x509 -in "$MCPB_SIGN_CERT" -noout -subject -issuer -sha1 -fingerprint
  security verify-cert -p codeSign -c "$MCPB_SIGN_CERT" -c "$MCPB_SIGN_INTERMEDIATE"
  /usr/bin/openssl verify -CAfile "$MCPB_SIGN_CA_BUNDLE" \
    -untrusted "$MCPB_SIGN_INTERMEDIATE" "$MCPB_SIGN_CERT"
  ```

  The builder checks the signed bundle’s exact bytes against the selected signer and the Apple
  chain. Keep the root in the local trust input and the intermediate in the bundle. Stop on a
  signing, trust or client install failure. After packaging, remove the temporary PEM key and
  export, and clear their shell variables. Retain the owner’s Keychain identity and secure backup.

## 3. Build the Mac DMG and matching libusb relink kit

- [ ] In the same isolated worktree and release shell, set `VERSION`, `BUILD_NUMBER`, `TEAM_ID`,
  `SIGN_IDENTITY` (the full **Developer ID Application** name), and `NOTARY_PROFILE`.
  Export the signing variables and build number, then run the signed Release build and audit.

  ```bash
  export BUILD_NUMBER TEAM_ID SIGN_IDENTITY NOTARY_PROFILE
  LIBUSB_RELINK_KIT= release/build-suite-dmg.sh "$VERSION" --audit-only
  ```

- [ ] Assemble `libusb Relink Kit.zip` following [libusb relink instructions](libusb-relink.md).
  Put `README.md`, the pinned `libusb-1.0.30.tar.bz2`, the exact
  `ArchiveProcessor-relink-inputs.zip`, and `relink-check.json` at the ZIP root. Include the
  complete, pinned, clean-machine build inputs and notices. Screen the inputs for secrets and
  private files before distributing them. On a clean Mac, modify libusb with a distinctive marker,
  build and locally sign Processor, find the marker in its executable, then launch it. Record the
  exact release version and commit, signed Processor executable and inputs ZIP hashes, toolchain,
  marker, modified executable hash and clean-machine result as specified in the relink instructions.
  Repeat this work if the signed Processor changes.
- [ ] Set `LIBUSB_RELINK_KIT` to the verified ZIP’s absolute path and package the same signed
  apps. Leave the signing variables set for this command. Run once at a time on a Mac available
  for Finder’s DMG layout step. Keep the final stapled bytes. The script writes the verified kit
  and the optional Agent Tools ZIP beside the DMG as `/tmp/libusb Relink Kit.zip` and
  `/tmp/ArchiveLab-Agent-Tools-<version>.zip`.

  ```bash
  export LIBUSB_RELINK_KIT
  release/build-suite-dmg.sh "$VERSION" --no-build
  dmg="/tmp/ArchiveLab-${VERSION}.dmg"
  codesign --verify --strict "$dmg"
  xcrun stapler validate "$dmg"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
  ```

- [ ] Keep the dSYMs the build step saved (`DSYM_DIR`, by default
  `~/Library/Developer/ArchiveSuite/dSYMs/<version>-<build>-<sha>/`, with `UUIDS.txt`) in the release
  record. `release/retain-dsyms.sh` refuses a build whose dSYMs do not match the apps, and testers’
  crash files can be symbolicated only against these exact files.
- [ ] Retain Apple’s accepted submission ID, review its notary log, and mount the image read-only.
  Confirm it shows only the three apps and the Applications shortcut. The libusb notice is inside
  the Processor. Compare `/tmp/libusb Relink Kit.zip` byte-for-byte with the verified kit. Extract the
  Agent Tools ZIP and confirm **Agent Tools** includes the extension, command,
  Skill and notices. Verify the command with `codesign --verify --all-architectures --strict` and
  run `archivelab --help` from a clean installation. Install the extension in a supported
  local client, grant only the scratch sample, and run a read-only search that returns a page
  link. Record the beta client result and require a successful trusted install for public.
  [Agent Tools setup](../README.md#archive-lab-with-an-agent) ·
  [Command reference](../packages/ArchiveSuiteCLI/README.md)
- [ ] On clean Apple silicon macOS, open the image as a fresh download, copy all three apps into
  `/Applications`, then open each from there. Test the current OS and the declared minimum
  supported OS on the release bytes. Use the sample for OCR, PDF helpers, Reader searches, Notes
  source links, diagnostics, log export and update checks. Record versions, results and any
  limitations in the release record. If signing, notarization, relink or cold launch fails, fix
  the cause and rebuild before sharing.

## 4. Build the signed Android release

- [ ] Set `ARCHIVE_ANDROID_KEYSTORE` and `ARCHIVE_ANDROID_KEY_ALIAS` to the established release
  identity and use the existing Keychain password entries. Confirm the encrypted offline
  keystore backup and recorded fingerprint. Verify the release Google Drive client matches
  `com.archivelabapp.capture` and the signing certificate. Use an unused `ANDROID_CODE`
  greater than every build already handed to testers, including the earlier signed smoke
  build. Keep the same signing key for upgrades. [Android release signing and backup](../ArchiveProcessor/ArchiveCapture/README.md)
- [ ] Build with the suite version, then verify the package, release signature and certificate
  fingerprint. Test a clean install and an in-place upgrade from the previous signed build
  with scratch data. Exercise Wi-Fi, queued-photo recovery and Drive on the exact release
  configuration. The physical accessory check follows in step 7.
  [Signed APK test guide](../ArchiveProcessor/scripts/E2E-PHONE-MAC.md#signed-android-release-apk)

  ```bash
  release/build-android-apk.sh "$VERSION" "$ANDROID_CODE"
  ANDROID_SDK_DIR="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-/opt/homebrew/share/android-commandlinetools}}"
  "$ANDROID_SDK_DIR/build-tools/36.0.0/apksigner" verify --print-certs "/tmp/ArchiveCapture-${VERSION}.apk"
  ```

## 5. Upload Archive Capture to TestFlight

- [ ] Register `com.archivelabapp.capture.ios` on the owner’s team *(done 2026-12-13 on Team `278GUHN39A`: Explicit App IDs registered for `com.archivelabapp.{capture.ios,processor,reader,notebook}`, App Store Connect record **Archive Capture** created with Apple ID `6846943969`, and GCP OAuth 2.0 clients for `com.archivelabapp.capture` + `com.archivelabapp.capture.ios` updated in project `870031273426`)*. Confirm provisioning, `Apple Distribution` certificate, release Drive configuration for this bundle ID, privacy disclosures, export
  compliance and beta review contact/test instructions. Record whether Cloud is ready for
  `W40.i4`. Set `IOS_BUILD` to an unused positive build number higher than prior uploads for
  marketing version `1.0.0`. The first upload is labelled **Beta 1** in the release record and
  What to Test text. Apple’s displayed version is `1.0.0 (build number)`.

  ```bash
  DEVELOPMENT_TEAM="$TEAM_ID" BUILD_NUMBER="$IOS_BUILD" SIGN_IDENTITY="Apple Distribution" \
    EXPORT_DESTINATION=upload release/build-ios-archive.sh 1.0.0
  ```

- [ ] In App Store Connect, open **TestFlight**, wait for processing, complete any compliance
  prompt, and confirm the exact build number. Add the build to the internal owner group first.
  For the closed group, add the build to an external group and submit beta review when required.
  Use named email invitations after approval. The archive step keeps the app’s dSYMs in
  `~/Library/Developer/ArchiveSuite/dSYMs/ios-<version>-<build>-<sha>/`; keep them with the record. Use the same numeric version and a fresh build
  number for each RC or public-aligned TestFlight build. Record the approved build and expiry
  and describe the iPhone availability in the release notes. The iPhone app is distributed
  through TestFlight. Keep any separately exported `.ipa` private, with its own checksum.
  [iPhone release metadata](../ArchiveProcessor/ArchiveCaptureiOS/README.md#builds-for-other-testers) ·
  [Apple’s external TestFlight steps](https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers/)

## 6. Stage and checksum the release files

- [ ] Copy the finished DMG, signed APK, Agent Tools ZIP, `libusb Relink Kit.zip` and
  [sample ZIP](../docs/sample-mini-archive.zip) into a fresh, private artifact directory. The sample
  ZIP includes credits. Windows and Linux users can read the notes and sample. The Mac apps
  require an Apple silicon Mac. Give each ZIP its own checksum. Upload both ZIPs to the same release
  page as the DMG and name them in the release notes. Add any other separately distributed asset to
  the same explicit list before hashing.
- [ ] From the checkout root, with `STAGE` set to that directory and `VERSION` set for this build,
  make and immediately verify `SHA256SUMS.txt` once all files have reached their final names and bytes.

  ```bash
  assets=("ArchiveLab-${VERSION}.dmg" "ArchiveCapture-${VERSION}.apk"
          "ArchiveLab-Agent-Tools-${VERSION}.zip"
          "libusb Relink Kit.zip" "sample-mini-archive.zip")
  release/make-checksums.sh generate "$STAGE" "${assets[@]}"
  release/make-checksums.sh verify "$STAGE" "${assets[@]}"
  ```

  For a local `.ipa` export, use the script on the export directory with the `.ipa` basename, and
  keep that manifest in the private record. Record the release manifest with the build details.
  When files are copied to a sharing destination, download into a clean directory and verify
  again against the same list. Keep GitHub’s automatically generated source archives outside
  this manifest. See the [tag plan](TAG_PLAN.md) for matching the published source commit.

## 7. Run the owner gates and Closed Beta

- [ ] **`W40.h3` — Owner release candidate.** With Tier-3 approval, retain the exact notarized
  DMG, signed APK, libusb ZIP, inventory and accepted TestFlight Beta 1 build. Install the three
  Mac apps from the DMG into `/Applications` on physical hardware. Dogfood on owner-authorized
  working copies and repeat the surviving Mac checks from the closed guided sessions.
  [Guided verification plan](../execution-plans/verification-phase/01-daemon-plan.md)
- [ ] **`W40.i4` — iPhone Part B.** On a physical iPhone running the TestFlight Beta 1 build, verify
  camera capture, Wi-Fi pairing and signed-in Google Drive relay through to the Mac. File device
  evidence against the actual Mac and iPhone builds. Cable Part A ran on a development build.
  [iPhone guided session](../verification/sessions/iphone-1.md)
- [ ] **`W52.capture-android-aoa-smoke` — Physical Android cable test.** Use the signed Mac app,
  signed APK and a real data cable. Start with debugging and networking off. Confirm physical
  accessory pairing, upload, interrupted-upload recovery and Finish on scratch. Then test the
  explicit ADB and Wi-Fi fallbacks. Record phone and OS, cable, pairing, reconnect and the tested
  compatibility profiles. [Device checklist](../execution-plans/items/W52.capture-android-aoa-smoke.md)
- [ ] **`W50.rc-student-dogfood` — Cold install.** After `W40.h3`, privately provide the
  [student packet](#prepare-the-student-packet), Mac installer and one phone install route to a
  history or humanities student for 6–8 hours. Ask for the feedback file. Triage every finding
  into `W40.fix-*` or `W50.rc-docs-sync` before public release.
- [ ] **Closed Beta report form.** Deploy the private [beta report form](../ops/beta-intake/README.md)
  on the owner’s Drive (one-time setup, steps 1–7), give each tester their own link, and send a test
  report end to end. Put each tester’s link in their copy of the invitation. Sessions collect reports
  with `ops/beta-intake/pull-reports.py` and triage them in `W50.beta-triage`. Archive the deployment
  when the beta ends.
- [ ] **Closed Beta.** After owner dogfooding, invite 3–5 historians for 1–2 weeks. Send the
  [invite](BETA_INVITE.md) with the tester’s report link, [Beta 1 notes](RELEASE_NOTES-beta.1.md), Quick Start, sample and
  verified private downloads. A GitHub draft is staging for maintainers. For a public repository,
  use owner-approved private sharing for downloads and keep prerelease tags local during the
  Closed Beta. TestFlight uses the named external group. Triage all issues and iterate in
  `1.0.0-rc.N`. Reverify changed workflows on the replacement build.
  Owner, 2026-12-09: the build that goes to testers is the hardened Beta 2 (`W50.beta2-cut`), cut after
  the rc2 sign-off and the fold-in items. Give each tester their private report link
  (`W50.beta-intake-app`); email is the fallback. Sessions reproduce each report and draft the reply
  (`W50.beta-triage`); the owner sends it. While the beta is open, only fixes and the named fold-in
  items change app code (`W50.beta-freeze-guard`).
- [x] **`W50.rc-branding-trademark-icons` — Owner sign-off (2026-12-13).** Reviewed USPTO Classes 9 and 42 and app-store/domain screens across N1–N10 plus Clio variants (`Kleio`/`Cleio`/`Cleo`) and `Archive ___` variations. Final names confirmed: **Archive Lab** (suite), **Archive Capture**, **Archive Processor**, **Archive Reader**, and **Archive Notebook** (eliminating the `archive-notes.com` and `SilverFast Archive Suite` overlaps). Final icons confirmed: **I1 Cut Corner** across macOS, iOS, and Android. Applied to bundle display names, UI copy, icons, DMG background/volume, and release docs; rebuilt and verified.
- [ ] **`W40.h4` — Owner public acceptance.** Record acceptance against the reconciled ledgers
  and passing candidate. Confirm the student findings have a disposition, the physical device
  and branding gates above are recorded, and the Closed Beta is clear of open S1/S2 defects
  (the two highest severity levels). Build and verify the final `1.0.0` bytes with public
  signing and matching version stamps. Require owner approval of that exact artifact inventory.

## 8. Publish Public 1.0.0

- [ ] Follow the [tag plan](TAG_PLAN.md) to publish the verified source and exact new annotated
  tag after approval. In the repository’s **Releases** view choose **Draft a new release**, select
  the published tag, title it **Archive Suite 1.0.0**, and paste the approved
  [public notes](RELEASE_NOTES-1.0.0.md). Remove the draft label and change relative links to
  absolute links at the published tag (GitHub's `/blob/<tag>/` for files and `/tree/<tag>/` for
  directories). Attach the staged files and `SHA256SUMS.txt`.
  Confirm the finished tag/commit, attachments, relink location, compatibility claims, and
  tested iPhone availability. Publish as a stable release. Verify access, downloads and hashes
  from outside the owner session, then check update discovery from the installed Mac apps.
  [GitHub release documentation](https://docs.github.com/en/repositories/releasing-projects-on-github/managing-releases-in-a-repository)
- [ ] **ArchiveOCRBench GitHub Pages.** Run `python3 ArchiveOCRBench/build.py --check` and the
  public site tests (`python3 -m unittest discover -s ArchiveOCRBench -p test_public_site.py`).
  Review the exact [public preview](../ArchiveOCRBench/public/index.html) and its assets with
  the owner for public sources, aggregate or otherwise cleared data, rights and credits, links,
  readability and private identifiers. After the owner clears publication, use the repository’s
  **Settings ▸ Pages** and approved publishing source. Stage only reviewed content from
  `ArchiveOCRBench/public/` with `index.html` at the Pages artifact root, using a Pages deployment
  workflow or a dedicated publishing branch. Keep private inputs and drafts out of that source.
  Check the live Pages URL, both report tabs, charts and source links from a signed-out browser,
  then record the deployed commit and URL. [GitHub Pages publishing sources](https://docs.github.com/en/pages/getting-started-with-github-pages/configuring-a-publishing-source-for-your-github-pages-site)
- [ ] **After `W40.h4`.** Run the separate owner-led
  [standalone Vision OCR retirement](../execution-plans/items/W42.int-s7-standalone.md).
  Link its users to Archive Suite, verify the notice and updater shutdown, and have the owner
  cut the final standalone release.

### Prepare the student packet

From the checkout root, run `python3 release/build-student-packet.py /path/to/private/folder`.
With Python 3.9+ and Pandoc installed, it writes **Archive Suite Student Trial.zip** with the offline Quick Start, practice scans and
feedback sheet. Use an existing private local folder outside the repository. Review the
[student handoff standard](../docs/STUDENT_HANDOFF_STANDARD.md) and test the unzipped packet offline
before handoff. Send the packet alongside the verified installer and phone access through the
owner’s private channel. Include the return date and use the same message for the student’s reply.
