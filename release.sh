#!/bin/zsh
# Build a release archive and everything that goes with it.
#
# The archive holds the signed apps, so a user needs no compiler: unzip, then double-click
# "Install WowSpan.command". The script also writes a checksum, so a download can be verified.
#
# With a Developer ID certificate and an notary keychain profile, the archive is notarised and
# stapled: macOS then opens it with a single click and no Gatekeeper block. Without them the
# archive is still produced and the script says what is missing.
set -e
dir=${0:A:h}
cd "$dir"
version=$(sed -n 's/^version=//p' build.sh | head -1)
[[ -n $version ]] || { print -u2 "release.sh: build.sh has no version line"; exit 1; }
name="wow-span-$version"
stage=$(mktemp -d "${TMPDIR%/}/wowspan-release.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir -p "$dir/dist"

print "Building $name"
"$dir/build.sh"

print "Running the tests"
/bin/zsh "$dir/tests/watcher.zsh" > /dev/null
/bin/zsh "$dir/tests/installer.zsh" > /dev/null
WOWSPAN_SELFTEST_TOPOLOGY=1 "$dir/WowSpan.app/Contents/MacOS/wow-span" --selftest > /dev/null
print "  all tests passed"

# The archive holds the built apps, the scripts, the installer and the source.
root="$stage/$name"
mkdir -p "$root"
for item in "WowSpan.app" "WowSpan Control.app" Control tests "Install WowSpan.command" \
            build.sh install.sh uninstall.sh wow-span-watch.sh main.swift Preferences.swift \
            DisplayLayout.swift GameInstall.swift VirtualDisplay.h unmirror.swift README.md LICENSE; do
  cp -R "$dir/$item" "$root/"
done
rm -rf "$root/tests"/*.log(N)

# Notarise before the archive is made, so the ticket is inside it.
identity=$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 -oE '"Developer ID Application[^"]*"' | tr -d '"' || true)
profile=${WOWSPAN_NOTARY_PROFILE:-wowspan}
if [[ -n $identity ]] && xcrun notarytool store-credentials "$profile" > /dev/null 2>&1; then
  print "Notarising with $identity"
  cd "$root"
  /usr/bin/ditto -c -k --keepParent "$name" "$dir/dist/$name.zip"
  cd "$dir/dist"
  xcrun notarytool submit "$dir/dist/$name.zip" --keychain-profile "$profile" --wait
  xcrun stapler staple "$dir/dist/$name.zip"
  xcrun stapler validate "$dir/dist/$name.zip"
  spctl --assess --type open --context context:primary-signature -v "$dir/dist/$name.zip"
else
  cd "$stage"
  /usr/bin/ditto -c -k --keepParent "$root" "$dir/dist/$name.zip"
  print "Not notarised: no Developer ID certificate or no notary credentials."
  print "  For a build macOS opens with one click, enrol at https://developer.apple.com,"
  print "  store the certificate in the keychain, then:"
  print "    xcrun notarytool store-credentials $profile"
  print "    $dir/release.sh"
fi

unzip -tq "$dir/dist/$name.zip"
cd "$dir/dist"
shasum -a 256 "$name.zip" > "$name.zip.sha256"
print "Archive: $dir/dist/$name.zip"
print "Checksum: $dir/dist/$name.zip.sha256"
cat "$name.zip.sha256"
print "Upload both files to the release."
