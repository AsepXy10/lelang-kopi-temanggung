#!/usr/bin/env bash
# resume-settle.sh — finish the Lelang Kopi Temanggung 3-lot demo on Onyx.
#
# Why this exists (verified on-chain 12 Dec 2026 ~14:10 WIB): the
# 11 Dec demo-testnet.sh run created LOT-1/2/3 and landed all bids
# (LOT-1 Kledung 4 GNOT / 5 bids, LOT-2 Wonokerso 0 bids,
# LOT-3 Ngadirejo 1 GNOT / 1 bid), but CloseLot never landed — all
# three lots still show Status: open, Pemenang: -, Resi: - on
# onyx.testnets.gno.land, with EndHeight long past. So settle
# (close + ship + confirm + refunds) has NOT run yet.
#
# DO NOT re-run demo-testnet.sh — it would create duplicate lots 4-6.
# This script runs only steps 4-7 of the demo against lots 1-3.
#
# Timing that matters: MarkShipped must land within the 30-block
# ShipWindow after CloseLot(1), and ClaimRefund(3) only works after
# LOT-3's ship deadline (CloseLot(3) height + 30). The order below
# ships LOT-1 immediately after closing it, then closes 2 and 3.
#
# Run on the PC in WSL from the repo root:  bash scripts/resume-settle.sh
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

PKG="gno.land/r/g1qg98dqy967f0y3jctfajafmps0p6ctywa8lhts/lelangkopi"
RPC="https://rpc.onyx.testnets.gno.land:443"
CHAINID="onyx-1"

command -v gnokey >/dev/null || { echo "gnokey not found on PATH."; exit 1; }
for k in seller rina agus dewi budi; do
  gnokey list 2>/dev/null | grep -q " $k " || { echo "Key '$k' missing in gnokey list."; exit 1; }
done

mk_tx() {
  echo "gnokey maketx call $1 --pkgpath $PKG --gas-fee 5000000ugnot --gas-wanted 5000000 --remote $RPC --chainid $CHAINID --broadcast --insecure-password-stdin"
}
TX_SELLER="$(mk_tx seller)"; TX_RINA="$(mk_tx rina)"; TX_AGUS="$(mk_tx agus)"
TX_DEWI="$(mk_tx dewi)";     TX_BUDI="$(mk_tx budi)"

height() {
  curl -fsS "$RPC/status" 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["sync_info"]["latest_block_height"])' 2>/dev/null || echo 0
}
call_ok() {
  local out
  out="$(printf '\n' | "$@" 2>&1)"
  echo "$out" | grep -E "GAS USED|HEIGHT:|EVENTS:|TX HASH|Error|panic" | head -6
  if echo "$out" | grep -qE "^TX HASH: +[A-Za-z0-9+/=]{10,}"; then return 0; fi
  echo "  (no tx hash — retrying once with -simulate skip)"
  out="$(printf '\n' | "$@" --simulate skip 2>&1)"
  echo "$out" | grep -E "GAS USED|HEIGHT:|EVENTS:|TX HASH|Error|panic" | head -6
  echo "$out" | grep -qE "^TX HASH: +[A-Za-z0-9+/=]{10,}"
}
step() { # step <label> <cmd...> — abort loudly on failure, state is on-chain
  local label="$1"; shift
  echo "-- $label"
  if ! call_ok "$@"; then
    echo "FAILED: $label — stop here, screenshot this output. Do not re-run blindly;"
    echo "check the lot page first: https://onyx.testnets.gno.land/r/g1qg98dqy967f0y3jctfajafmps0p6ctywa8lhts/lelangkopi"
    exit 1
  fi
}

echo "== Resume settle for lots 1-3 (height $(height)) =="

# LOT-1 happy path first: ship window is only 30 blocks after close.
step "CloseLot 1 (winner rina, 4 GNOT)"        $TX_SELLER --func CloseLot --args 1
step "MarkShipped 1 (resi)"                    $TX_SELLER --func MarkShipped --args 1 --args "JNE REG JT1234567890"
step "ConfirmReceipt 1 (rina)"                 $TX_RINA   --func ConfirmReceipt --args 1
step "ClaimAll seller (+4 GNOT proceeds)"      $TX_SELLER --func ClaimAll
step "ClaimAll agus (outbid refund 2.5)"      $TX_AGUS   --func ClaimAll
step "ClaimAll dewi (outbid refund 3)"        $TX_DEWI   --func ClaimAll
step "ClaimAll budi (outbid refund 3.5)"      $TX_BUDI   --func ClaimAll

# LOT-2 no bids -> closed, no winner. LOT-3 winner agus, never ships.
step "CloseLot 2 (no winner)"                  $TX_SELLER --func CloseLot --args 2
step "CloseLot 3 (winner agus, 1 GNOT)"        $TX_SELLER --func CloseLot --args 3
CLOSE3_H="$(height)"
TARGET=$((CLOSE3_H + 30))
echo "  waiting for height > $TARGET (LOT-3 ship deadline)..."
for _ in $(seq 1 120); do
  H="$(height)"; [ "$H" -gt "$TARGET" ] 2>/dev/null && break
  sleep 15
done
echo "  height $(height) — past $TARGET."
step "ClaimRefund 3 (agus, seller never shipped)" $TX_AGUS --func ClaimRefund --args 3
step "ClaimAll agus (+1 GNOT refund)"             $TX_AGUS --func ClaimAll

# Rina's first LOT-1 bid (2 GNOT) became claimable when agus outbid her;
# without this the realm keeps 2 GNOT and the "outbid refunded" story is
# incomplete. Last + non-fatal: if she already claimed, ClaimAll panics
# and that must not abort a settle that is otherwise done.
echo "-- ClaimAll rina (outbid refund 2, optional)"
call_ok $TX_RINA --func ClaimAll || echo "  (rina ClaimAll failed — maybe already claimed; settle itself is done)"

cat <<'EOF'

== Settle done. Verify: ==
  https://onyx.testnets.gno.land/r/g1qg98dqy967f0y3jctfajafmps0p6ctywa8lhts/lelangkopi:lot/1
  https://onyx.testnets.gno.land/r/g1qg98dqy967f0y3jctfajafmps0p6ctywa8lhts/lelangkopi:lot/2
  https://onyx.testnets.gno.land/r/g1qg98dqy967f0y3jctfajafmps0p6ctywa8lhts/lelangkopi:lot/3
Expected: LOT-1 settled, LOT-2 closed (no winner), LOT-3 refunded.
Screenshot this terminal output, then record the demo video.
EOF
