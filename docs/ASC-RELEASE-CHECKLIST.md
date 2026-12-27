# Shale App Store Connect & Homebrew Release Checklist

This checklist covers submitting **Shale** (`com.andrewbierman.shale`, Team `666HGMV2LU`) to **App Store Connect** (macOS, iPadOS, iOS) and shipping signed/notarized builds to `andrew-bierman/homebrew-tap` once the repo is ready to go public.

## 1. Pre-Submission Assets & Identifiers

- [x] `1024x1024` & `512x512` opaque PNG icons added to `App/Assets.xcassets/AppIcon.appiconset/`.
- [x] Bundle ID `com.andrewbierman.shale` (`Shale`, `UNIVERSAL`, Team `666HGMV2LU`) registered in Apple Developer Portal.
- [x] Bundle ID `com.andrewbierman.shale.quicklook` (`Shale Quick Look`, `UNIVERSAL`, ID `9J65HQVMGP`, Team `666HGMV2LU`) registered in Apple Developer Portal.
- [x] App Store Connect app record created (**Shale Markdown**, ID `6848336243`, SKU `shale-app-001`).
- [x] `App/ExportOptions-AppStore.plist`, `.github/workflows/testflight.yml`, and GitHub Actions ASC secrets (`APP_STORE_CONNECT_API_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID`, `APP_STORE_CONNECT_API_KEY_BASE64`) configured.
- [x] `App/PrivacyInfo.xcprivacy` matches App Store Connect privacy questionnaire:
  - Tracking: **No**
  - Data Collection: **None** (`NSPrivacyCollectedDataTypes` empty)
  - Required Reason APIs: `CA92.1` (UserDefaults) and `C617.1` (File Timestamp).
- [x] `ITSAppUsesNonExemptEncryption = false` is present in `App/Info.plist`.
- [x] Privacy Policy (`docs/PRIVACY.md`) and App Store listing copy (`docs/APP-STORE-LISTING.md`) drafted.

## 2. Archive & Upload to TestFlight / App Store Connect

`testflight.yml` does this on every new version tag. To archive by hand, check out the tag first (`git checkout vX.Y.Z`), because `main` holds the version `0.0.0`.

Always run release preflight checks and regenerate the Xcode project from `project.yml` before archiving:

```sh
./Scripts/release-preflight.sh
./Scripts/check-version.sh
xcodegen generate
```

### macOS Archive (`arm64`)

```sh
umask 022
nice -n 10 xcodebuild -project Shale.xcodeproj \
  -scheme Shale \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
  -archivePath ~/.cache/shale/Shale-macOS.xcarchive \
  -jobs 3 \
  archive
```

### iOS / iPadOS Archive

```sh
nice -n 10 xcodebuild -project Shale.xcodeproj \
  -scheme Shale \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath ~/.cache/shale/Shale-iOS.xcarchive \
  -jobs 3 \
  archive
```

Export & upload each `.xcarchive` via Xcode Organizer or `xcodebuild -exportArchive` with an `app-store-connect` `ExportOptions.plist` and ASC API key (`AuthKey_579A4P54C7.p8`).

## 3. App Review Metadata

- [x] Category: **Productivity** (`public.app-category.productivity`).
- [x] Screenshots captured in `docs/screenshots/`:
  - macOS (`docs/screenshots/macos/*.png`): `2560x1600` (Preview, Floating Glass Inline Editor, Split View, Pure Canvas).
  - iPadOS (`docs/screenshots/ipad/*.png`, `13-inch`): `2048x2732` (Preview, Inline Editor, Split View).
  - iOS (`docs/screenshots/ios/*.png`, `6.9-inch`): `1320x2868` (Preview, Inline Editor, Edit).
- [x] Screenshots uploaded to App Store Connect (verified `COMPLETE` in ASC `6848336243`: `APP_IPHONE_67` 3, `APP_IPAD_PRO_3GEN_129` 3, `APP_DESKTOP` 4).
- [x] App Review Notes drafted in `docs/APP-STORE-LISTING.md`.

## 4. Direct Distribution (Homebrew Tap — Developer ID + Notarization)

Once `andrew-bierman/shale` is made public:

1. Build & sign `Shale.app` for macOS using the `Release` configuration (so `App/Shale.entitlements` App Sandbox without outgoing-network entitlement is applied, matching `docs/PRIVACY.md`) with `Developer ID Application: Bierman Collective LLC (666HGMV2LU)` (`CODE_SIGN_STYLE=Manual`, `OTHER_CODE_SIGN_FLAGS="--options=runtime"`).
2. Zip the `.app` with `ditto -c -k --keepParent Shale.app Shale-<version>-arm64.zip`.
3. Notarize & staple:
   ```sh
   xcrun notarytool submit Shale-<version>-arm64.zip --key ~/.config/bierman-asc/private/AuthKey_579A4P54C7.p8 --key-id 579A4P54C7 --issuer f1c3497f-0df6-4b85-ad1c-55de20764ec5 --wait
   xcrun stapler staple Shale.app
   ```
4. Re-zip the stapled `Shale.app`, publish the GitHub Release on `andrew-bierman/shale`, and add `Casks/shale.rb` to `andrew-bierman/homebrew-tap`.
