#!/bin/zsh
# Builds Sign.app and installs it. Usage: mac/build.sh [target folder]
set -e
cd ${0:A:h}
target=${1:-/Applications}
command -v xcodegen >/dev/null || brew install xcodegen
../ios/build.sh  # always the latest iPhone app
mkdir -p build
xcodegen generate --quiet
app=build/derived/Build/Products/Release/Sign.app
rm -rf $app  # a new bundle each time, without files of earlier builds
xcodebuild -project Sign.xcodeproj -scheme Sign -configuration Release -derivedDataPath build/derived \
  -destination 'platform=macOS,arch=arm64' -quiet build
codesign --force --sign - $app 2>/dev/null  # Xcode does not always notice changes in the bundled files
codesign --verify --deep --strict $app
installed=$target/Sign.app new=$target/.Sign.new.app
# An installation that was interrupted has no Info.plist, but it has the Python core.
if [[ -e $installed && $(defaults read $installed/Contents/Info CFBundleIdentifier 2>/dev/null) != local.sign.mac \
      && ( -e $installed/Contents/Info.plist || ! -d $installed/Contents/Resources/signcli ) ]]; then
  echo "$installed is a different app. Choose another folder: mac/build.sh ~/Applications" >&2; exit 1
fi
# The old app only goes away when the new one is complete.
rm -rf $new
ditto $app $new
codesign --verify --deep --strict $new
rm -rf $installed
mv $new $installed
# Finder should load the icon preview from the installed app, not from the build folder.
pluginkit -r $PWD/$app/Contents/PlugIns/Thumbnail.appex 2>/dev/null || true
pluginkit -a $target/Sign.app/Contents/PlugIns/Thumbnail.appex || true
echo "Installed: $target/Sign.app"
