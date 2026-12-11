#!/usr/bin/env bash
# demo-testnet.sh — run the 3-lot Lelang Kopi Temanggung demo on the
# live Onyx testnet realm (deployed 8 Dec 2026).
#
# Usage:
#   ./scripts/demo-testnet.sh
#
# What it does (design brief §5, adapted from demo-local.sh):
#   LOT-1 (Arabika Kledung, reserve 2 GNOT): bidding war rina 2 → agus 2.5
#     → dewi 3 → budi 3.5 → rina 4 GNOT; close; ship with resi; buyer
#     confirms; seller claims 4 GNOT; outbid buyers claim refunds.
#   LOT-2 (Arabika Wonokerso, reserve 3 GNOT): NO bids — closes with no
#     winner, nothing to settle, no funds trapped.
#   LOT-3 (Robusta Ngadirejo, reserve 1 GNOT): single bid agus 1 GNOT;
#     seller NEVER ships — winner claims a full refund past ShipDeadline.
#
# Prerequisites (run on the PC, in WSL, from the repo root):
#   - gno v1.8.0 installed (gnokey on PATH).
#   - Five keys in gnokey's keybase: seller (the deploy key, already
#     funded) + rina, agus, dewi, budi. Create missing buyer keys with
#     an EMPTY passphrase (testnet-only, same convention as the deploy):
#       for k in rina agus dewi budi; do printf '\n\n' | gnokey add $k --insecure-password-stdin >/dev/null 2>&1; done
#     Then fund EACH key at https://faucet.gno.land (hCaptcha, 100 GNOT
#     per drip). The seller key keeps ~65 GNOT after the deploy
#     (100 - 35.02 deploy fee); buyers need ~10-20 GNOT each for bids
#     + fees, so one drip per key is enough.
#
# Testnet differences vs demo-local.sh (verified 8-9 Dec 2026):
#   - Gas: CreateLot/Bid use ~2.9-3.6M gas, so --gas-wanted 5000000.
#     Fee is 5000000ugnot (1:1 ratio, same as the proven Onyx deploy —
#     the local 2000000ugnot fee may be below Onyx's minimum gas price).
#     Worst case ~3 GNOT per tx; ~15 txs total, well within one drip.
#   - Onyx produces blocks continuously, so NO dummy-send padding:
#     the script polls the chain height and waits for EndHeight /
#     ShipDeadline to pass instead of retrying CloseLot blindly.
#   - --broadcast takes NO value (`--broadcast true` fails every call).
#   - If a call's simulation panics on Onyx, it is retried once with
#     `-simulate skip` (quirk reported by another entrant, brief §5).
#   - ClaimAll (not ClaimProceeds) pulls the seller's proceeds after
#     ConfirmReceipt — proven in the local demo (BUILD-LOG 7 Dec 2026).
#   - Durations are SHORT on purpose (60-block auctions, 30-block
#     ship/receipt windows) so the whole demo fits in ~15 minutes.
#     Onyx block time is a few seconds, so 60 blocks is only minutes.
#
# Verify afterwards at:
#   https://onyx.testnets.gno.land/r/g1qg98dqy967f0y3jctfajafmps0p6ctywa8lhts/lelangkopi:lot/1
#   (same URL with :lot/2 and :lot/3 — colon form, as in demo-local.sh)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

SELLER="seller"
RINA="rina"
AGUS="agus"
DEWI="dewi"
BUDI="budi"
PKG="gno.land/r/g1qg98dqy967f0y3jctfajafmps0p6ctywa8lhts/lelangkopi"
RPC="https://rpc.onyx.testnets.gno.land:443"
CHAINID="onyx-1"

command -v gnokey >/dev/null || { echo "gnokey not found on PATH. Install gno v1.8.0 first (see README)."; exit 1; }
command -v curl >/dev/null || { echo "curl not found."; exit 1; }

for k in "$SELLER" "$RINA" "$AGUS" "$DEWI" "$BUDI"; do
  gnokey list 2>/dev/null | grep -q " $k " || {
    echo "Key '$k' not found in gnokey keybase (gnokey list)."
    echo "Create it first, then fund it at https://faucet.gno.land (see header)."
    exit 1
  }
done

# Tx templates (one per role). --broadcast takes NO value.
mk_tx() { # mk_tx <key> -> prints the base maketx call command
  echo "gnokey maketx call $1 --pkgpath $PKG --gas-fee 5000000ugnot --gas-wanted 5000000 --remote $RPC --chainid $CHAINID --broadcast --insecure-password-stdin"
}
TX_SELLER="$(mk_tx "$SELLER")"
TX_RINA="$(mk_tx "$RINA")"
TX_AGUS="$(mk_tx "$AGUS")"
TX_DEWI="$(mk_tx "$DEWI")"
TX_BUDI="$(mk_tx "$BUDI")"

height() {
  # Current Onyx height via RPC status (python3 if available, else 0).
  if command -v python3 >/dev/null; then
    curl -fsS "$RPC/status" 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["sync_info"]["latest_block_height"])' 2>/dev/null || echo 0
  else
    echo 0
  fi
}
# call_ok <tx-cmd...> — runs a maketx call, returns 0 iff a TX HASH came back.
# On failure, retries once with -simulate skip (Onyx simulation quirk).
call_ok() {
  local out
  out="$(printf '\n' | "$@" 2>&1)"
  echo "$out" | grep -E "GAS USED|HEIGHT:|EVENTS:|TX HASH|Error" | head -6
  if echo "$out" | grep -qE "^TX HASH: +[A-Za-z0-9+/=]{10,}"; then return 0; fi
  echo "  (no tx hash — retrying once with -simulate skip)"
  out="$(printf '\n' | "$@" --simulate skip 2>&1)"
  echo "$out" | grep -E "GAS USED|HEIGHT:|EVENTS:|TX HASH|Error" | head -6
  echo "$out" | grep -qE "^TX HASH: +[A-Za-z0-9+/=]{10,}"
}
wait_height() { # wait_height <target> <why> — poll until chain passes target
  local target="$1" why="$2" h
  echo "  waiting for height > $target ($why)..."
  for _ in $(seq 1 120); do
    h="$(height)"
    if [ "$h" -gt "$target" ] 2>/dev/null; then echo "  height $h — past $target."; return 0; fi
    sleep 15
  done
  echo "Height still <= $target after ~30 min — aborting (check the RPC)."
  exit 1
}

echo "== 3-lot testnet demo on $PKG =="
echo "start height: $(height)"

echo "-- 1. Seller lists LOT-1 (Arabika Kledung Natural 10kg, reserve 2 GNOT)"
call_ok $TX_SELLER --func CreateLot \
  --args "Arabika Kledung Natural 10kg" --args "Temanggung, Jawa Tengah" \
  --args "Kledung" --args 1400 --args "arabika" --args "natural" \
  --args 10000 --args 86 --args 2026 --args 2000000 \
  --args 60 --args 10 --args 30 --args 30
H1="$(height)"

echo "-- 1b. Seller lists LOT-2 (Arabika Wonokerso Washed 25kg, reserve 3 GNOT)"
call_ok $TX_SELLER --func CreateLot \
  --args "Arabika Wonokerso Washed 25kg" --args "Temanggung, Jawa Tengah" \
  --args "Wonokerso" --args 1200 --args "arabika" --args "washed" \
  --args 25000 --args 84 --args 2026 --args 3000000 \
  --args 60 --args 10 --args 30 --args 30
H2="$(height)"

echo "-- 1c. Seller lists LOT-3 (Robusta Ngadirejo Honey 50kg, reserve 1 GNOT)"
call_ok $TX_SELLER --func CreateLot \
  --args "Robusta Ngadirejo Honey 50kg" --args "Temanggung, Jawa Tengah" \
  --args "Ngadirejo" --args 900 --args "robusta" --args "honey" \
  --args 50000 --args 80 --args 2026 --args 1000000 \
  --args 60 --args 10 --args 30 --args 30
H3="$(height)"
# Latest EndHeight ≈ max creation height + 60 (no anti-snipe extension:
# all bids land early, far from the end).
END_MAX=$(( (H1 > H2 ? H1 : H2) > H3 ? (H1 > H2 ? H1 : H2) : H3 ))
END_MAX=$((END_MAX + 60))

echo "-- 2. Bidding war on LOT-1: rina 2 → agus 2.5 → dewi 3 → budi 3.5 → rina 4 GNOT"
call_ok $TX_RINA --func Bid --args 1 --send 2000000ugnot
call_ok $TX_AGUS --func Bid --args 1 --send 2500000ugnot
call_ok $TX_DEWI --func Bid --args 1 --send 3000000ugnot
call_ok $TX_BUDI --func Bid --args 1 --send 3500000ugnot
call_ok $TX_RINA --func Bid --args 1 --send 4000000ugnot

echo "-- 3. LOT-3 single bid: agus 1 GNOT (reserve)"
call_ok $TX_AGUS --func Bid --args 3 --send 1000000ugnot
echo "   (LOT-2 gets NO bids — reserve 3 GNOT, on purpose.)"

echo "-- 4. Wait for all auctions to end, then close all three lots"
wait_height "$END_MAX" "auctions end (60 blocks after listing)"
call_ok $TX_SELLER --func CloseLot --args 1
call_ok $TX_SELLER --func CloseLot --args 2
call_ok $TX_SELLER --func CloseLot --args 3
CLOSE_H="$(height)"
echo "   LOT-1 winner: rina (4 GNOT). LOT-2: no winner. LOT-3 winner: agus (1 GNOT)."

echo "-- 5. LOT-1 happy path: ship + confirm + seller claims proceeds"
call_ok $TX_SELLER --func MarkShipped --args 1 --args "JNE REG JT1234567890"
call_ok $TX_RINA --func ConfirmReceipt --args 1
call_ok $TX_SELLER --func ClaimAll
echo "   (seller should have +4 GNOT claimable-paid; check the lot page)"

echo "-- 6. Outbid refunds on LOT-1: agus 2.5, dewi 3, budi 3.5 GNOT back"
call_ok $TX_AGUS --func ClaimAll
call_ok $TX_DEWI --func ClaimAll
call_ok $TX_BUDI --func ClaimAll

echo "-- 7. LOT-3 never ships: wait past ShipDeadline, winner claims full refund"
# ShipDeadline = close height + 30 blocks.
wait_height "$((CLOSE_H + 30))" "LOT-3 ShipDeadline (30 blocks after close)"
call_ok $TX_AGUS --func ClaimRefund --args 3

cat <<EOF

== Demo done. Verify at: ==
  https://onyx.testnets.gno.land/r/g1qg98dqy967f0y3jctfajafmps0p6ctywa8lhts/lelangkopi:lot/1
  https://onyx.testnets.gno.land/r/g1qg98dqy967f0y3jctfajafmps0p6ctywa8lhts/lelangkopi:lot/2
  https://onyx.testnets.gno.land/r/g1qg98dqy967f0y3jctfajafmps0p6ctywa8lhts/lelangkopi:lot/3
Expected: LOT-1 settled (winner rina, seller paid 4 GNOT),
LOT-2 closed with no winner, LOT-3 refunded (agus got 1 GNOT back).
Record the balances / lot pages in BUILD-LOG, then record the demo video.
EOF
