# Contributing to Clip Harbor

Build the app on a Mac with Xcode 16 or later by running `./Scripts/build-app.sh` from the repository root. Open `dist/Clip Harbor.app` and use sample data when testing.

Run `swift test` for shelf layout and filtering tests.

## Smoke tests

1. Copy two distinct strings and use Quick Paste to recover the first into TextEdit. Repeat with formatted text and a local file.
2. Enable screenshot capture and verify that you can find an imported screenshot by searching for text shown in it.
3. Verify that pausing capture and ignoring a source app keep new copies out of history.
4. Open the shelf on the built-in display and an external monitor, if available. Relaunch Clip Harbor and confirm that history and pins persist.
5. Search for a multiword phrase on the shelf, filter by collection, and press Down to select a result. Verify that Space previews it and that another copy leaves the preview in place.
6. Check a screenshot, a light color, a link, and a long paragraph together in Light and OLED. Verify that captions remain readable and that dragging restores the original content.

Test iCloud and Dropbox separately if your change affects those integrations.

## Reporting issues and submitting changes

Include your macOS version, Mac architecture, and the steps to reproduce the problem. Use sample clipboard contents in screenshots, logs, and examples. For a pull request, describe the user-visible change and the checks you ran.
