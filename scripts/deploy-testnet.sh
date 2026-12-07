#!/usr/bin/env bash
# deploy-testnet.sh — deploy the Lelang Kopi Temanggung realm to the
# Gno.land Onyx testnet.
#
# Usage:
#   ./scripts/deploy-testnet.sh <gnokey-name> <your-g1-address>
#
# Example:
#   ./scripts/deploy-testnet.sh cheskopi g1xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
#
# Prerequisites:
#   - gno v1.8.0 installed (gnokey on PATH).
#   - The key exists in gnokey's keybase and holds testnet GNOT.
#     Fund it first at https://faucet.gno.land (hCaptcha).
#   - The realm tests pass locally (run `gno test -v .` in r/lelangkopi).
#
# What it does:
#   1. Copies r/lelangkopi (realm files only — no tests, no filetests)
#      to a temp dir and rewrites the gnomod.toml module path to
#      gno.land/r/<your-g1>/lelangkopi (the local module name
#      gno.land/r/dev/lelangkopi is for local testing only).
#   2. Runs `gnokey maketx addpkg` on chain onyx-1
#      (RPC https://rpc.onyx.testnets.gno.land:443).
#   3. Prints the verification commands.
#
# This script only DEPLOYS. It does not submit anything to DoraHacks —
# that step is manual (repo + demo video links, Terms approved by you).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

KEYNAME="${1:-}"
G1="${2:-}"
RPC="https://rpc.onyx.testnets.gno.land:443"
CHAINID="onyx-1"

[ -n "$KEYNAME" ] || { echo "Usage: $0 <gnokey-name> <your-g1-address>"; exit 1; }
[ -n "$G1" ] || { echo "Usage: $0 <gnokey-name> <your-g1-address>"; exit 1; }
case "$G1" in
  g1*) ;;
  *) echo "ERROR: g1 address must start with 'g1' (got: $G1)"; exit 1 ;;
esac

command -v gnokey >/dev/null || { echo "gnokey not found on PATH. Install gno v1.8.0 first (see README)."; exit 1; }
gnokey list 2>/dev/null | grep -q "$KEYNAME" || { echo "Key '$KEYNAME' not found in gnokey keybase (gnokey list)."; exit 1; }

PKG="gno.land/r/${G1}/lelangkopi"
echo "== Deploying lelangkopi as $PKG =="
echo "   chain: $CHAINID ($RPC)"
echo "   key:   $KEYNAME"

# Sanity: tests must be green before any deploy.
# NOTE: gnowork.toml at the repo root breaks `gno test` offline (the
# workspace loader shadows the module cache), so it is moved aside
# for the test run and restored right after.
echo "== Running tests first =="
TEST_HOLD=""
if [ -f gnowork.toml ]; then TEST_HOLD=1; mv gnowork.toml /tmp/gnowork.toml.hold; fi
if ! (cd r/lelangkopi && gno test .); then
  [ -n "$TEST_HOLD" ] && mv /tmp/gnowork.toml.hold gnowork.toml
  echo "Tests FAILED — deploy aborted."
  exit 1
fi
[ -n "$TEST_HOLD" ] && mv /tmp/gnowork.toml.hold gnowork.toml
echo "Tests green."

# Stage a clean copy: realm files only, module path rewritten.
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/lelangkopi"
cp r/lelangkopi/lelangkopi.gno r/lelangkopi/render.gno "$TMP/lelangkopi/"
sed "s|module = \"gno.land/r/dev/lelangkopi\"|module = \"$PKG\"|" \
  r/lelangkopi/gnomod.toml > "$TMP/lelangkopi/gnomod.toml"
echo "== Staged files: =="
ls -la "$TMP/lelangkopi/"
grep '^module' "$TMP/lelangkopi/gnomod.toml"

echo
echo "This will broadcast a real transaction on the Onyx testnet"
echo "(gas paid from your faucet-funded key '$KEYNAME')."
read -r -p "Deploy $PKG ? [y/N] " answer
case "$answer" in
  y|Y|yes|YES) ;;
  *) echo "Aborted."; exit 0 ;;
esac

gnokey maketx addpkg "$KEYNAME" \
  --pkgpath "$PKG" \
  --pkgdir "$TMP/lelangkopi" \
  --gas-fee 5000000ugnot \
  --gas-wanted 10000000 \
  --remote "$RPC" \
  --chainid "$CHAINID" \
  --broadcast
# NOTE: --broadcast takes NO value (`--broadcast true` fails every
# maketx call with a usage error — Go flag parsing). Gas values are
# deliberately generous: a package deploy stores ~25KB of source
# (~100 ugnot/byte storage fee) plus execution gas; local calls
# already needed ~3.6M gas. If this still fails out-of-gas, raise
# --gas-wanted further.

cat <<EOF

== Deployed. Verify with: ==
  gnoweb (testnet): https://testnet.gno.land/r/${G1}/lelangkopi
  (or the Onyx gnoweb URL from the hackathon docs — Render shows the lots)

Next steps (manual):
  1. Create the demo lots from the README table with maketx call.
  2. Record the demo video.
  3. Submit on DoraHacks (repo + video links; approve Terms yourself).
EOF
