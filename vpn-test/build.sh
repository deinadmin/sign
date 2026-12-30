#!/bin/zsh
# Builds and signs the test app (build/VPNTest.ipa) and the pairing tool for the Mac (build/pair).
# With a UDID it uses a certificate for that device: ./build.sh [udid] [team]
# iOS only accepts an update that is signed for the same team as the installed app.
set -e
cd ${0:A:h}
mkdir -p build
xcodegen generate --quiet
common=(-project VPNTest.xcodeproj -configuration Release -quiet)
# At the same time, so each one needs its own folder.
xcodebuild $common -scheme pair -derivedDataPath build/derived-mac -destination 'platform=macOS,arch=arm64' \
  ONLY_ACTIVE_ARCH=YES build & pair=$!
xcodebuild $common -scheme VPNTest -derivedDataPath build/derived -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO build & app=$!
wait $pair
wait $app
cp build/derived-mac/Build/Products/Release/pair build/pair
rm -rf build/Payload build/unsigned.ipa build/VPNTest.ipa
mkdir build/Payload
ditto build/derived/Build/Products/Release-iphoneos/VPNTest.app build/Payload/VPNTest.app
(cd build && zip -qry unsigned.ipa Payload)
rm -rf build/Payload
python3 sign.py $PWD/build/unsigned.ipa $PWD/build/VPNTest.ipa $@
echo "Built: $PWD/build/VPNTest.ipa"
