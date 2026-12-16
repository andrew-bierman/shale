# Shale App Store Connect & Homebrew Release Checklist

This checklist covers submitting **Shale** (`com.andrewbierman.shale`, Team `666HGMV2LU`) to **App Store Connect** (macOS, iPadOS, iOS) and shipping signed/notarized builds to `andrew-bierman/homebrew-tap` once the repo is ready to go public.

## 1. Pre-Submission Assets & Identifiers

- [ ] Add a `1024x1024` PNG icon (no alpha channel for iOS) to `App/Assets.xcassets/AppIcon.appiconset/` and update `Contents.json` filenames.
- [ ] Verify bundle ID `com.andrewbierman.shale` is registered in the Apple Developer Portal (Capabilities: none required beyond App Sandbox on macOS).
- [ ] Create the app record in **App Store Connect** for macOS and iOS/iPadOS under `com.andrewbierman.shale`.
- [ ] Confirm `App/PrivacyInfo.xcprivacy` matches App Store Connect privacy questionnaire answers:
  - Tracking: **No**
  - Data Collection: **None** (`NSPrivacyCollectedDataTypes` empty)
  - Required Reason APIs: `CA92.1` (UserDefaults) and `C617.1` (File Timestamp).
- [ ] Confirm `ITSAppUsesNonExemptEncryption = false` is present in `App/Info.plist`.

## 2. Archive & Upload to TestFlight / App Store Connect

Always regenerate the Xcode project from `project.yml` before archiving:

```sh
xcodegen generate
```

### macOS Archive

```sh
nice -n 10 xcodebuild -project Shale.xcodeproj \
  -scheme Shale \
  -configuration Release \
  -destination 'generic/platform=macOS' \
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

Export & upload each `.xcarchive` via Xcode Organizer (or `xcodebuild -exportArchive` with an `app-store-connect` `ExportOptions.plist`).

## 3. App Review Metadata

- [ ] Category: **Productivity** (`public.app-category.productivity`).
- [ ] Screenshots:
  - macOS: `1280x800` or `2560x1600` (Inline Editor, Split View with Mermaid/tables, Floating Window).
  - iPadOS (`13-inch`) & iOS (`6.9-inch`): Preview + Inline Editor + Outline sidebar.
- [ ] App Review Notes: Explain that Shale is a pure file-based Markdown viewer/editor (`DocumentGroup`) with no account/login required, and include a sample `.md` file description.

## 4. Direct Distribution (Homebrew Tap — Developer ID + Notarization)

Once `andrew-bierman/shale` is made public:

1. Build & sign `Shale.app` for macOS with `Developer ID Application: Bierman Collective LLC (666HGMV2LU)` (`CODE_SIGN_STYLE=Manual`, hardened runtime enabled).
2. Zip the `.app` with `ditto -c -k --keepParent Shale.app Shale-<version>-arm64.zip`.
3. Notarize & staple:
   ```sh
   xcrun notarytool submit Shale-<version>-arm64.zip --keychain-profile "<notary-profile>" --wait
   xcrun stapler staple Shale.app
   ```
4. Re-zip the stapled `Shale.app`, publish the GitHub Release on `andrew-bierman/shale`, and add `Casks/shale.rb` to `andrew-bierman/homebrew-tap` (mirroring `Casks/abacus-app.rb` / `Casks/fantasma.rb`).
