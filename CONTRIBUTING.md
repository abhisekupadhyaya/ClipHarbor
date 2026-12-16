# Contributing to Clip Harbor

Build the app on a Mac with Xcode 16 or later by running `./Scripts/build-app.sh` from the repository root. Open `dist/Clip Harbor.app` and use sample data when testing.

## Smoke tests

1. Copy two distinct strings and use Quick Paste to recover the first into TextEdit. Repeat with formatted text and a local file.
2. Enable screenshot capture and verify that you can find an imported screenshot by searching for text shown in it.
3. Verify that pausing capture and ignoring a source app keep new copies out of history.
4. Open the shelf on the built-in display and an external monitor, if available. Relaunch Clip Harbor and confirm that history and pins persist.

Test iCloud and Dropbox separately if your change affects those integrations.

## Reporting issues and submitting changes

Include your macOS version, Mac architecture, and the steps to reproduce the problem. Use sample clipboard contents in screenshots, logs, and examples. For a pull request, describe the user-visible change and the checks you ran.
