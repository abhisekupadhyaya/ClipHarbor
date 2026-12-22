# Clip Harbor

Clip Harbor is a local-first clipboard manager for macOS 14 Sonoma and later. It runs in the menu bar and helps you find and paste earlier copies.

![Top Shelf in OLED mode with search, filters and clipboard previews](Docs/Shelf.png)

## Features

- Search clipboard history by text, content type, source app, or collection.
- Recover recent clips from Quick Paste or an adjustable shelf below the menu bar.
- Pin and combine clips, create text snippets, and set reminders.
- Extract text from images with on-device OCR. Screenshot capture is opt-in.

## Get Clip Harbor from GitHub Actions

1. Open **Actions → Build Clip Harbor** in this repository.
2. Open a successful run, or select **Run workflow** to build a fresh copy.
3. Download `ClipHarbor-macOS-arm64.zip` from the run’s **Artifacts** section.
4. Unzip the download and move **Clip Harbor.app** to Applications.

The workflow builds an ad hoc signed app for Apple silicon. If macOS blocks the downloaded build, consult [Apple’s instructions for opening a trusted app](https://support.apple.com/en-us/102445).

## Build on a Mac with developer tools

Use Xcode 16 or later, or matching Command Line Tools that provide the macOS Swift SDK. The Swift package has no third-party dependencies.

1. Open Terminal in this folder.
2. Run `./Scripts/build-app.sh`.
3. Open `dist/Clip Harbor.app`. For regular use, move the bundle to Applications first to keep its location stable for permissions and login registration.

The script creates a locally signed app for the architecture of the build Mac. `CONFIGURATION=debug ./Scripts/build-app.sh` packages a debug build. The default signing identity is ad hoc. You can supply `SIGNING_IDENTITY` and `BUNDLE_ID` for a different local signing setup.

## Use the app

Click the paperclip in the menu bar and choose **Appearance**, or open **Settings → General** to switch between System, Light, Dark, and OLED. OLED uses black backgrounds and fine borders. Clip Harbor remembers the choice on this Mac.

| Action | Default |
| --- | --- |
| Open Quick Paste | Control–Command–V |
| Save the current clipboard | Control–Option–Shift–C |
| Show or close the Top Shelf | Control–Command–S |
| Paste a recent item | Control–Command–1 through 9, then 0 for the tenth |
| Navigate Quick Paste | Up and Down arrows |
| Paste the selection | Return |
| Paste as plain text | Shift–Return |
| Copy the selection | Command–Return |
| Preview or return to results | Command–P |

Start in automatic or manual capture mode. The menu bar provides Capture Clipboard, Pause/Resume, the Library, and Settings. In the Library, filter by content type, source app, pins, or collection. Use Command-click to select several clips and combine them in oldest-to-newest order. A text-only combined clip pastes as joined text. Mixed clips put their supported representations on the pasteboard, and the receiving app decides what to accept.

### Top Shelf

Press **Control–Command–S** to open the shelf under the menu bar on the screen under the pointer. Pinned clips appear first. Use **Settings → Shelf** to adjust its position, enable hover activation, or choose what a click does.

- Click **Search clipboard** or press **Command–F** to search your saved history. Choose a type, the pin, or a collection to narrow the results. The counts follow your search.
- Press **Down** to leave the search field and select the first result. Scroll horizontally or use the chevrons or arrow keys to browse. **Space** toggles a preview and **Return** activates the selected clip.
- Drag a clip into another app, or right-click to copy, paste, pin, or change its collections. Use **+** to create a collection in the Library.
- Press **Esc** to leave a preview, clear an active search, or close the shelf.

Use the **+** menu in the Library to write a Quick Note, pull text from an image, or sample a screen color. For saved text, the clip’s **More** menu opens the Writing Tools editor. Standard AppKit Writing Tools are available on Macs where the system supports them. Saving an edit creates another clip. [Apple Developer Documentation](https://developer.apple.com/documentation/appkit/customizing-writing-tools-behavior-for-system-views)

## Permissions and local data

- Direct paste uses Accessibility permission. Without it, the app copies the clip so you can paste with Command–V. Changing the app’s signing identity or bundle location can require granting permissions again.
- Snippet expansion is off by default. To use it, turn it on under Shortcuts, grant system permissions if prompted, and create a shortcut such as `;welcome` on a text clip. Type it and press Tab. Expansion checks macOS Secure Input and respects pause and ignored-app rules.
- Screenshot capture is opt-in. The default Desktop watcher recognizes standard English screenshot filenames. Choose a dedicated screenshot folder to import new supported images regardless of their filenames. Existing files serve as a baseline. Image analysis runs locally using Vision. Recognizable sensitive text can cause an image to be skipped when detection is enabled.
- Date reminders use macOS notifications when permitted. Source-app reminders and the in-app reminder fallback require Clip Harbor to be running in the menu bar. Enable Launch at Login to resume checking after signing in.
- Clipboard records and assets are stored at `~/Library/Application Support/ClipHarbor`. Capture rules, retention, and deletion are in Settings. File items are references to the original path, which must still exist to reuse the file. The original stays in place when a clip is deleted.
- Defaults are 30-day history, a 50 MB per-item limit, preservation of pinned and collected items, and best-effort secret detection. Clipboard and screenshot polling can miss items replaced before the next sample. Source-app attribution is best effort.

## Optional integrations

### Mac-to-Mac iCloud sync

The default local build keeps iCloud unavailable. To enable sync, configure a Mac App ID and a CloudKit container in your Apple Developer account. Use the same signed build and Apple Account on both Macs. The CloudKit private database needs a `ClipHarborItem` record type with `stamp` (Date/Time), `deleted` (Int64), and `content` (Asset), plus a queryable Record ID index. Deploy the schema before switching to production.

```sh
BUNDLE_ID=com.example.clipharbor \
TEAM_ID=YOURTEAMID \
SIGNING_IDENTITY="Apple Development: Your Name (YOURTEAMID)" \
CLOUD_CONTAINER=iCloud.com.example.clipharbor \
PROVISIONING_PROFILE="/path/to/ClipHarbor.provisionprofile" \
./Scripts/build-app.sh
```

Enable sync in Settings on both Macs. It exchanges new and changed clips and collections periodically using the private database. Deletion markers prevent an offline edit from restoring a deleted item. Referenced files remain path references. File contents that were never stored as part of a clip must be accessible on the other Mac separately. `CLOUD_ENVIRONMENT=Production` selects the production CloudKit environment with compatible signing.

### Dropbox

Configure a scoped Dropbox app with `files.content.write` and `sharing.write`. Save an access token in Settings. The token is stored in Keychain. The app uses a developer-supplied access token and does not refresh it automatically. After it expires, supply a fresh token.

Choose **Share via Dropbox…** from a file or image clip, then confirm the upload. The app uploads a single file to the app’s Dropbox scope and copies the resulting view link. Files must be below 150 MB and Dropbox’s sharing policies apply. [Dropbox HTTP API](https://www.dropbox.com/developers/documentation/http/documentation#files-upload)

## Source map

| File | Responsibility |
| --- | --- |
| `Sources/ClipHarbor/App.swift` | App lifecycle, menu bar, panels, destination focus, shelf placement |
| `Sources/ClipHarbor/Models.swift` | Clip types, pasteboard representations, preferences, privacy rules |
| `Sources/ClipHarbor/Library.swift` | Local persistence, search, OCR, retention, collections, reminders |
| `Sources/ClipHarbor/SystemServices.swift` | Clipboard observation, direct paste, global shortcuts, expansion, folder monitoring |
| `Sources/ClipHarbor/Views.swift` | Quick Paste, Library, and clip previews |
| `Sources/ClipHarbor/Shelf.swift` | Shelf layout, controls, and preview |
| `Sources/ClipHarbor/ShelfSession.swift` | Search results, filters, and keyboard selection |
| `Sources/ClipHarbor/ShelfCard.swift` | Clip content, source icons, and timestamps |
| `Sources/ClipHarbor/Appearance.swift` | Appearance modes and shared panel controls |
| `Sources/ClipHarbor/ClipPresentation.swift` | Clip labels, path and link formatting, and badges |
| `Sources/ClipHarbor/HarborMark.swift` | App icon and in-app mark |
| `Sources/ClipHarbor/Settings.swift` | Onboarding, settings, shortcut recording, Writing Tools editor |
| `Sources/ClipHarbor/Integrations.swift` | Opt-in CloudKit sync and Dropbox sharing |

## Contributing

See [Contributing](CONTRIBUTING.md) for the local build, smoke tests, and what to include in a bug report.
