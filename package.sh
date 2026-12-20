#!/bin/zsh
# Builds the Mac release downloads into dist/ (Onkey.app for Apple silicon + Intel):
#   Onkey-Mac.dmg  the download for people: open it and drag Onkey into Applications
#   Onkey-Mac.zip  what the in-app updater downloads; keep the name
# The Windows downloads (Onkey-Windows-Setup.exe and Onkey-Windows.zip) are built on Windows
# by .github/workflows/windows-release.yml and attached to the release when it's published.
# Needs a Mac with the Xcode Command Line Tools.
set -euo pipefail
root="${0:A:h}"
dist="$root/dist"
# Versions are always three parts (4.4.1, 4.5.0), never two (4.4).
mac=$(sed -n 's|.*<key>CFBundleShortVersionString</key><string>\(.*\)</string>.*|\1|p' "$root/Mac/build.sh")
win=$(sed -n 's|.*Version = "\(.*\)";.*|\1|p' "$root/Windows/Source/Program.cs")
if ! print -r -- "$mac" | grep -Eqx '[0-9]+\.[0-9]+\.[0-9]+' || [[ "$mac" != "$win" ]]; then
    echo "Version must be MAJOR.MINOR.PATCH and match: Mac/build.sh has '$mac', Program.cs has '$win'." >&2
    exit 1
fi
echo "Packaging Onkey $mac (tag the release v$mac)"
rm -rf "$dist"
mkdir -p "$dist"

# Notarizing (Apple checks the app for malware and vouches for it, so it opens with no
# warning) needs a Developer ID, see "Code signing" in README.md. Set ONKEY_SIGN_IDENTITY
# and ONKEY_NOTARY_PROFILE (a profile saved with `xcrun notarytool store-credentials`).
notary="${ONKEY_NOTARY_PROFILE:-}"
if [[ -n "$notary" && -z "${ONKEY_SIGN_IDENTITY:-}" ]]; then
    echo "ONKEY_NOTARY_PROFILE needs ONKEY_SIGN_IDENTITY too." >&2
    exit 1
fi
notarize() {
    echo "Notarizing ${1:t} (this takes a few minutes)..."
    xcrun notarytool submit "$1" --keychain-profile "$notary" --wait
}

"$root/Mac/build.sh" --no-install
if [[ -n "$notary" ]]; then
    ditto -c -k --keepParent "$root/Mac/Onkey.app" "$dist/notarize.zip"
    notarize "$dist/notarize.zip"
    rm "$dist/notarize.zip"
    xcrun stapler staple "$root/Mac/Onkey.app"
fi
ditto -c -k --norsrc --keepParent "$root/Mac/Onkey.app" "$dist/Onkey-Mac.zip"
"$root/Mac/make-dmg.sh" "$root/Mac/Onkey.app" "$dist/Onkey-Mac.dmg"
if [[ -n "$notary" ]]; then
    codesign --force --timestamp --sign "$ONKEY_SIGN_IDENTITY" "$dist/Onkey-Mac.dmg"
    notarize "$dist/Onkey-Mac.dmg"
    xcrun stapler staple "$dist/Onkey-Mac.dmg"
    spctl --assess --type open --context context:primary-signature -v "$dist/Onkey-Mac.dmg"
fi
rm -rf "$root/Mac/Onkey.app"

ls -lh "$dist"
