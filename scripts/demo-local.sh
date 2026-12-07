#!/usr/bin/env bash
# demo-local.sh — run the Lelang Kopi Temanggung demo on a local gnodev.
#
# Usage:
#   ./scripts/demo-local.sh                                  (read-only: render check)
#   ./scripts/demo-local.sh <seller> <buyer1> <buyer2>       (full tx demo)
#
# The three keys must exist in gnokey's keybase first:
#   for k in seller buyer1 buyer2; do printf '\n\n' | gnokey add $k --insecure-password-stdin >/dev/null 2>&1; done
# (Empty passphrase = unencrypted local-dev keys only. Never do this
#  for a key that holds real value.)
#
# How the demo works (verified end-to-end on 2026-12-07, VM + the
# author's PC — see BUILD-LOG):
#   - gnodev is started with -add-account so each key holds 100 GNOT
#     of play money. gnodev's own _default key is a genesis account
#     only and does NOT appear in `gnokey list`; use your own keys.
#   - `gnokey maketx call` takes --broadcast with NO value. Writing
#     `--broadcast true` makes every call fail with a usage error
#     (Go flag parsing: "true" becomes an extra positional arg).
#   - CreateLot/Bid need ~2.9-3.6M gas: use --gas-wanted 5000000
#     and --gas-fee 2000000ugnot (the old 2M wanted ran out of gas).
#   - gnodev local produces NO empty blocks: the chain height only
#     advances on transactions (successful tx +2 blocks, failed tx +0).
#     A CloseLot retry loop alone can therefore never reach EndHeight;
#     successful dummy sends are used to pad blocks between attempts.
#   - Anti-snipe extends EndHeight +10 blocks on every late bid, so
#     CloseLot is retried until it succeeds (up to 40 attempts).
#   - gnoweb realm sub-paths use a COLON: /r/dev/lelangkopi:lot/1
#     (the slash form 404s for missing lots on some setups).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

SELLER="${1:-}"
BUYER1="${2:-}"
BUYER2="${3:-}"
PKG="gno.land/r/dev/lelangkopi"
RPC="127.0.0.1:26657"

command -v gnodev >/dev/null || { echo "gnodev not found on PATH. Install gno v1.8.0 first (see README)."; exit 1; }
command -v gnokey >/dev/null || { echo "gnokey not found on PATH."; exit 1; }

# Tx templates (one per role). --broadcast takes NO value.
mk_tx() { # mk_tx <key> -> prints the base maketx call command
  echo "gnokey maketx call $1 --pkgpath $PKG --gas-fee 2000000ugnot --gas-wanted 5000000 --remote $RPC --chainid dev --broadcast --insecure-password-stdin"
}
TX_SELLER="$(mk_tx "${SELLER:-seller}")"
TX_B1="$(mk_tx "${BUYER1:-buyer1}")"
TX_B2="$(mk_tx "${BUYER2:-buyer2}")"

if [ -n "$SELLER" ]; then
  for k in "$SELLER" "$BUYER1" "$BUYER2"; do
    gnokey list 2>/dev/null | grep -q " $k " || { echo "Key '$k' not found in gnokey keybase (gnokey list). Create it first (see header)."; exit 1; }
  done
  GNODEV_ARGS=(-add-account "$SELLER=100000000ugnot" -add-account "$BUYER1=100000000ugnot" -add-account "$BUYER2=100000000ugnot")
else
  GNODEV_ARGS=()
fi

echo "== Starting gnodev (realm: $PKG) =="
gnodev local ./r/lelangkopi "${GNODEV_ARGS[@]}" >/tmp/gnodev-lelangkopi.log 2>&1 &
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

if [ -z "$SELLER" ]; then
  cat <<EOF

== Read-only demo done. To run the full tx demo, re-run with three keys: ==
  ./scripts/demo-local.sh seller buyer1 buyer2

Demo transactions (run in order; the seller lists, two different
buyers bid, then close / ship / confirm / claim):
  # 1. Seller lists lot 1 (Arabika Kledung Natural 10kg, reserve 2 GNOT, duration 10 blocks)
  $TX_SELLER --func CreateLot \\
    --args "Arabika Kledung Natural 10kg" --args "Temanggung, Jawa Tengah" \\
    --args "Kledung" --args 1400 --args "arabika" --args "natural" \\
    --args 10000 --args 86 --args 2026 --args 2000000 \\
    --args 10 --args 10 --args 30 --args 30

  # 2. Buyer 1 bids 2 GNOT, buyer 2 bids 2.5 GNOT (different keys)
  $TX_B1 --func Bid --args 1 --send 2000000ugnot
  $TX_B2 --func Bid --args 1 --send 2500000ugnot

  # 3. Push blocks with dummy sends until past EndHeight, then close.
  #    (Failed CloseLot attempts do NOT advance the chain — only
  #    successful txs do — so pad with sends, then CloseLot.)
  $TX_SELLER --func CloseLot --args 1

  # 4. Seller ships with a resi note (before ShipDeadline)
  $TX_SELLER --func MarkShipped --args 1 --args "JNE REG 1234567890"

  # 5. Winner (buyer2) confirms receipt -> payment moves to seller's claimable
  $TX_B2 --func ConfirmReceipt --args 1

  # 6. Seller pulls the proceeds (NOTE: ClaimAll, not ClaimProceeds —
  #    ClaimProceeds is only the auto-release when the buyer never
  #    confirms; see BUILD-LOG 2026-12-07, brief discrepancy #1)
  $TX_SELLER --func ClaimAll

  # 7. Outbid buyer pulls their refund
  $TX_B1 --func ClaimAll

Check the result at http://127.0.0.1:8888/r/dev/lelangkopi:lot/1
(colon form — it should show Status: settled, winner buyer2).
EOF
  exit 0
fi

# --- Full tx demo (three keys) ---
height() {
  # Current chain height via RPC status (python3 if available, else 0).
  if command -v python3 >/dev/null; then
    curl -fsS "http://$RPC/status" | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["sync_info"]["latest_block_height"])'
  else
    echo 0
  fi
}
B1_ADDR="$(gnokey list | grep " $BUYER1 " | sed -E 's/.*addr: (g1[0-9a-z]+).*/\1/')"
send1() { # one dummy send (1 ugnot) to advance the chain by ~2 blocks
  printf '\n' | gnokey maketx send "$SELLER" --to "$B1_ADDR" --send 1ugnot \
    --gas-fee 1000000ugnot --gas-wanted 2000000 --remote "$RPC" --chainid dev \
    --broadcast --insecure-password-stdin >/dev/null 2>&1 || true
}
# call_ok <tx-cmd...> — runs a maketx call, returns 0 iff a TX HASH came back
call_ok() {
  local out
  out="$(printf '\n' | "$@" 2>&1)"
  echo "$out" | grep -E "GAS USED|HEIGHT:|EVENTS:|TX HASH|Error" | head -6
  echo "$out" | grep -qE "^TX HASH: +[A-Za-z0-9+/=]{10,}"
}

echo "== Running the full tx demo: seller=$SELLER buyer1=$BUYER1 buyer2=$BUYER2 =="
echo "start height: $(height)"

echo "-- 1. CreateLot (lot 1, seller)"
call_ok $TX_SELLER --func CreateLot \
  --args "Arabika Kledung Natural 10kg" --args "Temanggung, Jawa Tengah" \
  --args "Kledung" --args 1400 --args "arabika" --args "natural" \
  --args 10000 --args 86 --args 2026 --args 2000000 \
  --args 10 --args 10 --args 30 --args 30

echo "-- 2a. Bid buyer1 2 GNOT"
call_ok $TX_B1 --func Bid --args 1 --send 2000000ugnot

echo "-- 2b. Bid buyer2 2.5 GNOT"
call_ok $TX_B2 --func Bid --args 1 --send 2500000ugnot

echo "-- 3. CloseLot (seller; retry with dummy sends until EndHeight passes)"
CLOSED=0
for i in $(seq 1 40); do
  if call_ok $TX_SELLER --func CloseLot --args 1; then CLOSED=1; break; fi
  echo "  close attempt $i failed (lot still open), padding a block..."
  send1
done
[ "$CLOSED" = 1 ] || { echo "CloseLot FAILED after 40 tries — aborting."; exit 1; }
echo "Lot closed."

echo "-- 4. MarkShipped (seller)"
call_ok $TX_SELLER --func MarkShipped --args 1 --args "JNE REG 1234567890"

echo "-- 5. ConfirmReceipt (buyer2, the winner)"
call_ok $TX_B2 --func ConfirmReceipt --args 1

echo "-- 6. ClaimAll (seller proceeds, 2.5 GNOT)"
call_ok $TX_SELLER --func ClaimAll

echo "-- 7. ClaimAll (buyer1 refund, 2 GNOT)"
call_ok $TX_B1 --func ClaimAll

echo "== Demo done. Open http://127.0.0.1:8888/r/dev/lelangkopi:lot/1 to see Status: settled. =="
echo "gnodev keeps running until you press Ctrl-C."
wait $GNODEV_PID
