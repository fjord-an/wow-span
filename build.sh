#!/bin/zsh
# Build wow-span and code-sign it.
#
set -e
cd ${0:A:h}

swiftc -O -swift-version 5 -import-objc-header VirtualDisplay.h main.swift -o wow-span
swiftc -O unmirror.swift -o unmirror

# Use the platform's normal designated requirement. A bundle identifier alone does not prove
# who signed the code. Ad-hoc builds may need new macOS grants when the binary changes.
identity=$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 -oE '"(Apple Development|Developer ID Application)[^"]*"' | tr -d '"' || true)
if [[ -z $identity ]]; then
  echo "build.sh: no signing certificate available; an updated binary may need new macOS permissions." >&2
fi

# The bundle is the only thing we ship: one binary, one bundle id, one TCC identity.
bundle=WowSpan.app
rm -rf "$bundle"
mkdir -p "$bundle/Contents/MacOS"
cp wow-span "$bundle/Contents/MacOS/wow-span"
cat > "$bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleDisplayName</key><string>WowSpan</string>
  <key>CFBundleExecutable</key><string>wow-span</string>
  <key>CFBundleIdentifier</key><string>com.scottlandes.wow-span</string>
  <key>CFBundleName</key><string>WowSpan</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>2.2.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

codesign -f -s "${identity:--}" --timestamp=none "$bundle"
codesign --verify --strict "$bundle"

# The bare binary is a second TCC identity; drop it so there is only one app to grant.
rm -f wow-span

./WowSpan.app/Contents/MacOS/wow-span --selftest
