#!/bin/bash
# Exercises the pure logic that is worth pinning down: verification-code extraction against
# realistic message samples, the LRC lyric parsing behind the lyrics panel, the library's search
# ranking, what the clipboard history keeps, and what the notch shows when a speaker goes silent
# or a control fails (against stand-in speakers; nothing touches the network).
#
# Not a SwiftPM test target: the package is a single executable target, and testing one would mean
# splitting the app into a library plus a shim. Compiling the handful of files each suite touches
# is enough to do that.
set -e
cd "$(dirname "$0")/.."

SRC="Sources/NotchApp"
BUILD="$(mktemp -d)"
status=0

run_suite() {
    local name="$1"
    shift
    echo "== $name"
    swiftc -o "$BUILD/$name" "$@"
    "$BUILD/$name" || status=1
    echo
}

run_suite codefinder \
    Tests/CodeFinderTests/main.swift \
    "$SRC/VerificationCodeFinder.swift" \
    "$SRC/MIME.swift" \
    "$SRC/IMAPMailReader.swift" \
    "$SRC/MailAccount.swift" \
    "$SRC/Keychain.swift"

run_suite lyrics \
    Tests/LyricsTests/main.swift \
    "$SRC/LyricsProvider.swift"

run_suite librarysearch \
    Tests/LibrarySearchTests/main.swift \
    "$SRC/LibrarySearch.swift"

run_suite clipboard \
    Tests/ClipboardTests/main.swift \
    "$SRC/ClipboardHistory.swift"

run_suite nowplaying \
    Tests/NowPlayingTests/main.swift \
    "$SRC/MediaSource.swift" \
    "$SRC/PlayerCommand.swift" \
    "$SRC/SonosController.swift" \
    "$SRC/SonosLibrary.swift" \
    "$SRC/PlaylistGenerator.swift" \
    "$SRC/SpotifyPlayer.swift" \
    "$SRC/SpotifyAuth.swift" \
    "$SRC/SecretFile.swift"

exit $status
