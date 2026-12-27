#!/bin/zsh
# Builds the iPhone app as an unsigned IPA: ios/build/Sign.ipa. Sign it with `sign`.
set -e
cd ${0:A:h}
mkdir -p build
xcodebuild -project Sign.xcodeproj -scheme Sign -configuration Release -derivedDataPath build/derived \
  -destination 'generic/platform=iOS' -skipPackagePluginValidation -quiet \
  CODE_SIGNING_ALLOWED=NO ALWAYS_EMBED_SWIFT_STANDARD_LIBRARIES=NO build
rm -rf build/Payload build/Sign.ipa
mkdir build/Payload
ditto build/derived/Build/Products/Release-iphoneos/Sign.app build/Payload/Sign.app
(cd build && zip -qry Sign.ipa Payload)
rm -rf build/Payload
echo "Built: $PWD/build/Sign.ipa"
