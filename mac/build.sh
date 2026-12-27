#!/bin/zsh
# Builds Sign.app and installs it. Usage: mac/build.sh [target folder]
set -e
cd ${0:A:h}
target=${1:-/Applications}
command -v xcodegen >/dev/null || brew install xcodegen
../ios/build.sh  # always the latest iPhone app
mkdir -p build
xcodegen generate --quiet
xcodebuild -project Sign.xcodeproj -scheme Sign -configuration Release -derivedDataPath build/derived \
  -destination 'platform=macOS,arch=arm64' -quiet build
app=build/derived/Build/Products/Release/Sign.app
codesign --force --sign - $app 2>/dev/null  # Xcode does not always notice changes in the bundled files
codesign --verify --deep --strict $app
if [[ -e $target/Sign.app && $(defaults read $target/Sign.app/Contents/Info CFBundleIdentifier 2>/dev/null) != local.sign.mac ]]; then
  echo "$target/Sign.app is a different app. Choose another folder: mac/build.sh ~/Applications" >&2; exit 1
fi
rm -rf $target/Sign.app
ditto $app $target/Sign.app
# Finder should load the icon preview from the installed app, not from the build folder.
pluginkit -r $PWD/$app/Contents/PlugIns/Thumbnail.appex 2>/dev/null || true
pluginkit -a $target/Sign.app/Contents/PlugIns/Thumbnail.appex || true
echo "Installed: $target/Sign.app"
