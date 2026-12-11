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
# NOTE: run the tests WITH gnowork.toml in place (workspace mode).
# Moving it aside was tried on 7 Dec 2026 and BROKE the test run on
# this machine: without the workspace the loader treats the realm
# itself ("gno.land/r/dev/lelangkopi") as a remote module to download
# and fails with "invalid package". In workspace mode the tests pass
# (the nt deps download once, then come from the module cache).
echo "== Running tests first =="
(cd r/lelangkopi && gno test . ) || { echo "Tests FAILED — deploy aborted."; exit 1; }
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

printf '\n' | gnokey maketx addpkg "$KEYNAME" \
  --pkgpath "$PKG" \
  --pkgdir "$TMP/lelangkopi" \
  --gas-fee 50000000ugnot \
  --gas-wanted 50000000 \
  --remote "$RPC" \
  --chainid "$CHAINID" \
  --broadcast \
  --insecure-password-stdin
# NOTE: --broadcast takes NO value (`--broadcast true` fails every
# maketx call with a usage error — Go flag parsing).
# NOTE 2: the deploy key was created with an EMPTY passphrase via
# `gnokey add --insecure-password-stdin`, so it must be signed the
# same way (empty password piped via --insecure-password-stdin).
# The interactive "Enter password" prompt FAILS for such a key with
# "unrecognized KDF type" (proven 7 Dec 2026) — do not remove this
# flag. The interactive [y/N] confirm above still reads from the
# terminal; only the addpkg call uses the piped empty password.
# NOTE 3: gas for a package deploy is FAR above a normal realm call.
# Measured on Onyx 7 Dec 2026 (attempt 5): the addpkg simulation used
# 35,022,550 gas against a 10,000,000 gas-wanted and died "out of gas"
# (the tool itself suggested gas-wanted 36,773,678 = used + 5%).
# The 25KB of realm source is parsed/compiled on-chain, so the old
# estimate (storage ~100 ugnot/byte + ~3.6M execution) was wrong by
# ~6x. Values are now 50,000,000 / 50,000,000ugnot (margin above the
# measured use; fee ratio 1 ugnot/gas). Balance check: the faucet
# drip was 100 GNOT, so a 50 GNOT worst-case fee still leaves room
# for the demo lots. If this still fails out-of-gas, raise both
# numbers together (keep the 1:1 ratio).

cat <<EOF

== Deployed. Verify with: ==
  gnoweb (testnet): https://onyx.testnets.gno.land/r/${G1}/lelangkopi
  (or the Onyx gnoweb URL from the hackathon docs — Render shows the lots)

Next steps (manual):
  1. Create the demo lots from the README table with maketx call.
  2. Record the demo video.
  3. Submit on DoraHacks (repo + video links; approve Terms yourself).
EOF
