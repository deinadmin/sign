#!/bin/zsh
# Builds the iPhone app as an unsigned IPA: ios/build/Sign.ipa. Sign it with `sign`.
set -e
cd ${0:A:h}
mkdir -p build
# The build number is the date of the last change, so the Mac app can tell whether an iPhone has this version.
number=$(cd .. && git ls-files -zco --exclude-standard ios sync mac/Thumbnail 2>/dev/null | grep -zv '\.md$' \
  | xargs -0 stat -f %m 2>/dev/null | sort -n | tail -1) || true
number=$(date -r ${number:-$(date +%s)} +%y%m%d%H%M)
xcodebuild -project Sign.xcodeproj -scheme Sign -configuration Release -derivedDataPath build/derived \
  -destination 'generic/platform=iOS' -skipPackagePluginValidation -quiet \
  CURRENT_PROJECT_VERSION=$number CODE_SIGNING_ALLOWED=NO ALWAYS_EMBED_SWIFT_STANDARD_LIBRARIES=NO build
rm -rf build/Payload build/Sign.ipa
mkdir build/Payload
ditto build/derived/Build/Products/Release-iphoneos/Sign.app build/Payload/Sign.app
(cd build && zip -qry Sign.ipa Payload)
rm -rf build/Payload
echo "Built: $PWD/build/Sign.ipa"
