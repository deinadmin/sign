#!/bin/zsh
# Puts everything Sign.app needs into its bundle: the Python core, the `sign`
# command and the external tools with their libraries. Runs as a build phase.
# Usage: mac/bundle.sh <Sign.app>
set -e
contents=${1:A}/Contents
project=${0:A:h:h}
path+=(/opt/homebrew/bin /usr/local/bin)
prefix=$(brew --prefix)
helpers=$contents/Helpers libs=$contents/Frameworks
mkdir -p $helpers $libs $contents/Resources/{bin,Licenses}

# Copies a file: put <mode> <source> <target>. Not with `install`: it swaps in a temporary file inside the app,
# which macOS sometimes refuses ("sandbox detected … Operation not permitted").
put() {
  rm -f $3
  cp -X $2 $3
  chmod $1 $3
}

rsync -a --delete --exclude __pycache__ --exclude .DS_Store $project/signcli/ $contents/Resources/signcli/
put 755 $project/bin/sign $contents/Resources/bin/sign

# The iPhone app, unsigned. Sign installs it on paired devices with a certificate of the user.
if [[ -f $project/ios/build/Sign.ipa ]]; then
  put 644 $project/ios/build/Sign.ipa $contents/Resources/Sign.ipa
  put 644 $project/ios/LICENSE "$contents/Resources/Licenses/Sign for iPhone LICENSE.txt"
elif [[ $CONFIGURATION == Release ]]; then
  echo "error: the iPhone app is missing. Run ios/build.sh first (mac/build.sh does)." >&2; exit 1
fi

# Copies a file and all Homebrew libraries it uses, and makes them find each other.
typeset -A seen
embed() {
  local source=$1 target=$2 dep
  [[ -n ${seen[$target]} ]] && return
  seen[$target]=1
  put 755 $source $target
  [[ $target == $libs/* ]] && install_name_tool -id @rpath/${target:t} $target 2>/dev/null
  for dep in $(otool -L $source | awk 'NR > 1 { print $1 }' | grep "^$prefix/"); do
    [[ ${dep:t} == ${source:t} ]] && continue
    embed $dep $libs/${dep:t}
    install_name_tool -change $dep @executable_path/../Frameworks/${dep:t} $target 2>/dev/null
  done
  codesign --force --sign - $target 2>/dev/null
}
for tool in zsign cloudflared; do
  command -v $tool >/dev/null || brew install $tool
  embed $(command -v $tool) $helpers/$tool
done
# zsign already brings this OpenSSL along. It opens .p12 files whose password has umlauts.
openssl=$(otool -L $(command -v zsign) | awk '/libcrypto/ { print $1 }')
openssl=${openssl:h:h}
embed $openssl/bin/openssl $helpers/openssl
embed $openssl/lib/ossl-modules/legacy.dylib $libs/legacy.dylib

for name in zsign cloudflared ${openssl:t} minizip-ng xz zstd; do
  for file in $prefix/opt/$name/(LICENSE|COPYING)*(N.); do
    put 644 $file "$contents/Resources/Licenses/$name ${${file:t}%.txt}.txt"
  done
done

if otool -L $helpers/* $libs/*.dylib | grep -q "^[[:space:]]*$prefix"; then
  echo "error: a bundled tool still depends on Homebrew" >&2; exit 1
fi
