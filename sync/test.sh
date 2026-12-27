#!/bin/zsh
# Runs the tests of the sync package. The Worker runs on this Mac, nothing reaches Cloudflare. Needs Node.js.
set -e
cd "${0:A:h}"
command -v npx >/dev/null || { echo "Install Node.js first: brew install node" >&2; exit 1; }
port=${PORT:-8791}
log=$(mktemp)
export WRANGLER_SEND_METRICS=false
(cd Worker && exec npx --yes wrangler@4.177.0 dev --port $port --inspector-port 0 --show-interactive-dev-session=false) >$log 2>&1 </dev/null &
worker=$!
stop() { pkill -P $worker || true; kill $worker || true; rm -f $log } 2>/dev/null
trap stop EXIT
trap 'exit 1' INT TERM
for i in {1..120}; do
  # Another program on this port must not pass for the Worker.
  kill -0 $worker 2>/dev/null || { cat $log >&2; exit 1; }
  grep -q "Ready on" $log && break
  sleep 0.5
done
[[ $(curl -fsS -m 5 http://127.0.0.1:$port/) == "sign-sync 1" ]] || { cat $log >&2; exit 1; }
SIGN_WORKER=http://127.0.0.1:$port swift test
