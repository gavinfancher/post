#!/bin/sh
# Builds post.app in ./build: a release binary, the Info.plist and the icon, signed ad hoc.
set -eu
cd "$(dirname "$0")/.."
flags=$(./scripts/sdk-flags.sh)
swift build -c release --arch arm64 $flags
app=build/post.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --arch arm64 $flags --show-bin-path)/Post" "$app/Contents/MacOS/Post"
# Built against an SDK older than 26 (or stamped as if it were), post gets the old window look.
sdk=$(vtool -show-build "$app/Contents/MacOS/Post" | awk '$1 == "sdk" {print $2}')
if [ "${sdk%%.*}" -lt 26 ]; then echo "error: built for the macOS $sdk SDK; post needs 26 or later" >&2; exit 1; fi
cp Resources/Info.plist "$app/Contents/Info.plist"
if [ ! -f build/AppIcon.icns ]; then
  swift scripts/make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
# The built-in Google client (see `post client bundle`). Not in git: it holds the client secret.
if [ -f Resources/oauth-client.json ]; then cp Resources/oauth-client.json "$app/Contents/Resources/oauth-client.json"; fi
# Sign with an Apple-issued identity when there is one. macOS ties each keychain item to the app that
# saved it: for an app signed by an Apple team, to the team (so rebuilds keep access); for anything else
# (ad-hoc, or a self-made certificate), to that exact build, so every rebuild loses its keychain items.
# A free "Apple Development" certificate (Xcode > Settings > Accounts > Manage Certificates) is enough.
# POST_SIGN_IDENTITY overrides.
# The hardened runtime keeps other programs from loading code into post, which holds your Gmail sign-in.
identity="${POST_SIGN_IDENTITY:-}"
if [ -z "$identity" ]; then
  identity=$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application|Apple Development/ {print $2; exit}')
fi
if [ -n "$identity" ]; then
  codesign --force --options runtime --sign "$identity" --timestamp=none "$app"
else
  echo "note: ad-hoc signing; keychain items won't survive a rebuild. See scripts/build-app.sh" >&2
  codesign --force --options runtime --sign - --timestamp=none "$app"
fi
echo "built $app"
