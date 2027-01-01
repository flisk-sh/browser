#!/bin/sh
set -e
cd "$(dirname "$0")"
mkdir -p build/browser.app/Contents/MacOS
# The speech library (flisk-sh/control ADR 0020). Without Rust the app hears through Flisk.
# compile <out> [arch]: without an arch, for this Mac. A release asks for both, so one download runs on every Mac.
compile() {
  out=$1; arch=${2:-$(uname -m)}
  sh tinyasr.sh "$arch"
  voice=""
  [ -f "build/tinyasr/$arch/libtinyasr.a" ] && voice="-I build/tinyasr/include -L build/tinyasr/$arch -ltinyasr"
  swiftc -O *.swift $voice ${2:+-target "$2-apple-macos14.0"} -Xlinker -weak_framework -Xlinker Translation -o "$out"
}
if [ -n "$UNIVERSAL" ]; then
  compile build/browser-arm64 arm64
  compile build/browser-x86_64 x86_64
  lipo -create build/browser-arm64 build/browser-x86_64 -output build/browser.app/Contents/MacOS/browser
else compile build/browser.app/Contents/MacOS/browser; fi
# version keys for the Updates popover: version from package.json, build = git short sha
VER=$(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' ../package.json | head -1); VER=${VER:-0.0.0}
SHA=$(git -C .. rev-parse --short HEAD 2>/dev/null || echo local)
mkdir -p build/browser.app/Contents/Resources
# interface languages: validate, then copy the catalogs (i18n/*.json) into the bundle so they travel with the app
[ -x ~/.bun/bin/bun ] && ~/.bun/bin/bun i18n/check.ts
rm -rf build/browser.app/Contents/Resources/i18n; mkdir -p build/browser.app/Contents/Resources/i18n
cp i18n/*.json build/browser.app/Contents/Resources/i18n/
# the engine travels too, for a copy installed outside the checkout (see EngineDir.swift)
sh ship-engine.sh build/browser.app/Contents/Resources
[ -d Resources ] && cp -R Resources/. build/browser.app/Contents/Resources/ || true
cat > build/browser.app/Contents/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>en</string><key>CFBundleAllowMixedLocalizations</key><true/>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleName</key><string>browser</string><key>CFBundleExecutable</key><string>browser</string>
<key>CFBundleShortVersionString</key><string>$VER</string><key>CFBundleVersion</key><string>$SHA</string>
<key>CFBundleIdentifier</key><string>si.flisk.browser</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>si.flisk.browser</string><key>CFBundleURLSchemes</key><array><string>flisk-browser</string></array></dict>
<dict><key>CFBundleURLName</key><string>si.flisk.browser.web</string><key>CFBundleTypeRole</key><string>Viewer</string><key>CFBundleURLSchemes</key><array><string>http</string><string>https</string></array></dict></array>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
<key>LSFileQuarantineEnabled</key><true/>
<key>NSAppleEventsUsageDescription</key><string>browser asks Dia for its tabs when you import from it.</string>
<key>NSMicrophoneUsageDescription</key><string>Control listens while its panel is open and the microphone is red. This Mac turns what you say into words; in other languages the sound is sent to Flisk, which does not keep it.</string>
</dict></plist>
P
# signing. Default is ad hoc, which is fine for running locally and carries NO entitlements, so sites outside this app's own
# associated domains cannot use passkeys (the page sees the "partial passkey support" state; the app offers the system browser).
#   SIGN_ID    codesign identity, e.g. "Developer ID Application: Name (TEAMID)". Unset or "-" means ad hoc.
#   PROFILE    path to the .provisionprofile that carries com.apple.developer.web-browser.public-key-credential
#   TEAM_ID    the 10 character team id in that profile
# With SIGN_ID, PROFILE and TEAM_ID the passkey entitlement is signed in; with SIGN_ID alone the app is signed without it.
APP=build/browser.app; SIGN_ID=${SIGN_ID:--}
ENT=build/browser.entitlements; rm -f "$ENT" "$APP/Contents/embedded.provisionprofile"
if [ "$SIGN_ID" != "-" ] && [ -n "$PROFILE" ] && [ -n "$TEAM_ID" ]; then
  cp browser.entitlements "$ENT"
  /usr/libexec/PlistBuddy -c "Add :com.apple.application-identifier string $TEAM_ID.si.flisk.browser" -c "Add :com.apple.developer.team-identifier string $TEAM_ID" "$ENT"
  cp "$PROFILE" "$APP/Contents/embedded.provisionprofile"
fi
if [ "$SIGN_ID" = "-" ]; then codesign --force --sign - "$APP"
elif [ -f "$ENT" ]; then codesign --force --options runtime --timestamp --sign "$SIGN_ID" --entitlements "$ENT" "$APP"
else   # no passkey profile: still sign in the Apple events entitlement (Dia import) and the microphone entitlement (Control)
  printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.automation.apple-events</key><true/><key>com.apple.security.device.audio-input</key><true/></dict></plist>' > build/events.entitlements
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" --entitlements build/events.entitlements "$APP"; fi
echo built mac/build/browser.app
