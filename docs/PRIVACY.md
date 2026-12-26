# Privacy Policy for Shale

**Effective Date:** December 20, 2026

Shale ("Shale Markdown") is a local, file-based Markdown viewer and editor for macOS, iPadOS, and iOS.

## Data Collection

**Shale collects zero personal data.**

- **No accounts or sign-in:** Shale has no user accounts. Reading and editing local files does not require a sign-in.
- **No analytics or telemetry:** Shale does not include third-party analytics SDKs, crash-reporting trackers, or advertising frameworks.
- **No uploads of your files:** Shale does not upload, transmit, or share your documents, file paths, or settings.
- **Images linked from your Markdown:** If a document contains an image with an `https` URL, the preview pane (Preview mode, and the preview side of Split) downloads that image to display it. The host of that URL receives the request, so it learns your device's IP address and that an image was asked for (the request sends `Accept: image/*`). A document can trigger a tracking-pixel request just by being opened in Preview, so open Markdown you do not trust with that in mind. Downloaded images can be kept in the app's on-device URL cache so they load again without another request. Shale does not upload the document with the request, and Shale has no server that receives it. Code highlighting, math, and diagrams are rendered on device. On iPhone and iPad this download can leave the device. The Mac App Store build (and any Release macOS build signed with `App/Shale.entitlements`) is sandboxed without the outgoing-network entitlement, so the download is blocked there. Debug or unsandboxed local macOS builds can still fetch linked `https` images.
- **Unsaved text on iPhone and iPad:** Text in a document you have not saved yet is kept in the app's own storage on your device until you save or discard it.
- **Local & iCloud files only:** Documents are opened, edited, and saved directly through Apple's standard document and sandboxing APIs (`DocumentGroup`). Preferences are stored locally on your device (`UserDefaults` and, on macOS, optionally `~/.config/shale/config.json`).

## Contact

If you have any questions about this Privacy Policy, please open an issue on the [Shale GitHub repository](https://github.com/andrew-bierman/shale).
