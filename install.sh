#!/bin/zsh
# Installs dependencies and links `sign` into ~/.local/bin.
set -e
root=${0:A:h}
bindir=${SIGN_BIN_DIR:-$HOME/.local/bin}

for tool in zsign cloudflared; do
  command -v $tool >/dev/null || brew install $tool
done
xcrun --find devicectl >/dev/null || { echo "Xcode 15 or newer is required for direct installs." >&2; exit 1 }

chmod +x $root/bin/sign
mkdir -p $bindir $root/{certs,tweaks,signed}
chmod 700 $root/certs
if [[ -e $bindir/sign && ! -L $bindir/sign ]]; then
  echo "$bindir/sign already exists and is not a link. Remove it first." >&2; exit 1
fi
ln -sfn $root/bin/sign $bindir/sign
echo "Installed: $bindir/sign -> $root/bin/sign"
[[ ":$PATH:" == *":$bindir:"* ]] || echo "Add this to ~/.zshrc: export PATH=\"$bindir:\$PATH\""
