#!/usr/bin/env bash
# demo-local.sh — run the Lelang Kopi Temanggung realm on a local gnodev
# node and demo the full auction lifecycle.
#
# Usage:
#   ./scripts/demo-local.sh              # read-only checks + print tx commands
#   ./scripts/demo-local.sh <key-name>   # also run the demo txs with that key
#
# The key must exist in gnokey's keybase (`gnokey list`) and hold dev
# funds. gnodev local prefunds its default deploy key; any key you add
# with `gnokey add` needs funds first (locally: gnodev -add-account).
# gnoweb: http://127.0.0.1:8888/r/dev/lelangkopi
# RPC:    127.0.0.1:26657, chain-id dev
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

KEYNAME="${1:-}"
PKG="gno.land/r/dev/lelangkopi"
RPC="127.0.0.1:26657"

command -v gnodev >/dev/null || { echo "gnodev not found on PATH. Install gno v1.8.0 first (see README)."; exit 1; }
command -v gnokey >/dev/null || { echo "gnokey not found on PATH."; exit 1; }

echo "== Starting gnodev (realm: $PKG) =="
gnodev local ./r/lelangkopi >/tmp/gnodev-lelangkopi.log 2>&1 &
GNODEV_PID=$!
trap 'echo; echo "== Stopping gnodev (pid $GNODEV_PID) =="; kill $GNODEV_PID 2>/dev/null || true' EXIT

echo "== Waiting for RPC on $RPC =="
for _ in $(seq 1 60); do
  curl -fsS "http://$RPC/status" >/dev/null 2>&1 && break
  sleep 1
done
curl -fsS "http://$RPC/status" >/dev/null || { echo "gnodev did not come up. See /tmp/gnodev-lelangkopi.log"; exit 1; }
echo "gnodev is up."
sleep 5 # gnoweb lags the RPC listener; without this the check 404s on slow starts

echo "== Verifying the realm loads in gnoweb =="
curl -fsS "http://127.0.0.1:8888/r/dev/lelangkopi" | grep -q "Lelang Kopi Temanggung" \
  && echo "Render OK: realm home page serves." \
  || { echo "WARNING: realm home page did not contain the expected title."; }

height() {
  # Current chain height via RPC status (python3 if available, else 0).
  if command -v python3 >/dev/null; then
    curl -fsS "http://$RPC/status" | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["sync_info"]["latest_block_height"])'
  else
    echo 0
  fi
}

wait_height() {
  # wait_height <target> — poll until the chain reaches the target height.
  local target="$1" h
  h="$(height)"
  if [ "$h" = "0" ]; then echo "(no python3: sleeping 65s instead of polling height)"; sleep 65; return 0; fi
  echo "waiting for height >= $target (now $h)..."
  while [ "$h" -lt "$target" ]; do sleep 2; h="$(height)"; done
  echo "height $h reached."
}

TX="gnokey maketx call $KEYNAME --pkgpath $PKG --gas-fee 1000000ugnot --gas-wanted 2000000 --remote $RPC --chainid dev --broadcast true"

if [ -z "$KEYNAME" ]; then
  cat <<EOF

== Read-only demo done. To run the full tx demo, re-run with a key: ==
  ./scripts/demo-local.sh <your-gnokey-name>

Demo transactions (run in order; wait for the height between steps):
  # 1. Seller lists lot 1 (Arabika Kledung Natural 10kg, reserve 2 GNOT)
  $TX --func CreateLot \\
    --args "Arabika Kledung Natural 10kg" --args "Temanggung, Jawa Tengah" \\
    --args "Kledung" --args 1400 --args "arabika" --args "natural" \\
    --args 10000 --args 86 --args 2026 --args 2000000 \\
    --args 60 --args 10 --args 30 --args 30

  # 2. Buyer 1 bids 2 GNOT, buyer 2 bids 2.5 GNOT (different keys)
  $TX --func Bid --args 1 --send 2000000ugnot
  $TX --func Bid --args 1 --send 2500000ugnot

  # 3. Wait until height passes EndHeight (start + 60), then close
  $TX --func CloseLot --args 1

  # 4. Seller ships with a resi note (before ShipDeadline)
  $TX --func MarkShipped --args 1 --args "JNE REG 1234567890"

  # 5. Winner confirms receipt -> payment moves to seller's claimable
  $TX --func ConfirmReceipt --args 1

  # 6. Seller pulls the proceeds (NOTE: ClaimAll, not ClaimProceeds —
  #    ClaimProceeds is only the auto-release when the buyer never
  #    confirms; see BUILD-LOG 2026-12-07, brief discrepancy #1)
  $TX --func ClaimAll

  # 7. Outbid buyer pulls their refund
  $TX --func ClaimAll

EOF
  exit 0
fi

gnokey list 2>/dev/null | grep -q "$KEYNAME" || { echo "Key '$KEYNAME' not found in gnokey keybase (gnokey list). Aborting tx demo."; exit 1; }

echo "== Running the full tx demo with key '$KEYNAME' =="
H0="$(height)"; echo "start height: $H0"

echo "-- 1. CreateLot (lot 1)"
$TX --func CreateLot \
  --args "Arabika Kledung Natural 10kg" --args "Temanggung, Jawa Tengah" \
  --args "Kledung" --args 1400 --args "arabika" --args "natural" \
  --args 10000 --args 86 --args 2026 --args 2000000 \
  --args 60 --args 10 --args 30 --args 30

echo "-- 2. Bid 2 GNOT (as $KEYNAME) and 2.5 GNOT"
$TX --func Bid --args 1 --send 2000000ugnot
echo "NOTE: the second bid needs a DIFFERENT key (a bidder cannot be the seller, and one key = one bidder here)."
echo "Run manually: gnokey maketx call <buyer2-key> --pkgpath $PKG --func Bid --args 1 --send 2500000ugnot --gas-fee 1000000ugnot --gas-wanted 2000000 --remote $RPC --chainid dev --broadcast true"
read -r -p "Press Enter after the second bid (or Ctrl-C to stop here)... "

END_HEIGHT=$((H0 + 60))
wait_height "$END_HEIGHT"

echo "-- 3. CloseLot"
$TX --func CloseLot --args 1

echo "-- 4. MarkShipped"
$TX --func MarkShipped --args 1 --args "JNE REG 1234567890"

echo "-- 5. ConfirmReceipt (run with the WINNER's key; $KEYNAME only if it won)"
read -r -p "Press Enter to confirm receipt as $KEYNAME (Ctrl-C to do it manually)... "
$TX --func ConfirmReceipt --args 1

echo "-- 6. ClaimAll (seller proceeds)"
$TX --func ClaimAll

echo "== Demo done. Open http://127.0.0.1:8888/r/dev/lelangkopi to see the lot. =="
echo "gnodev keeps running until you press Ctrl-C."
wait $GNODEV_PID
