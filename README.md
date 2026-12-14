# Lelang Kopi Temanggung

**A coffee-lot auction on Gno.land where the bid stays locked until the
beans arrive.**

Built solo for the **Gnome Tavern hackathon** (DoraHacks, Gno.land
testnet). Submissions close **Friday 18 December 2026, 08:00 WIB**;
judging 18–21 December; winners announced 21 December.

## The problem

Temanggung (Central Java) grows excellent arabica and robusta, but a
smallholder selling a 10 kg lot online today has two bad options: get
paid after delivery (and risk never being paid) or demand payment
upfront (and ask the buyer to trust a stranger). Both sides eat the
risk, so most sales stay offline and local.

## How it works

A seller lists a **structured coffee lot** — origin, village, altitude,
varietal, process, weight, cupping score, harvest year — with a reserve
price and a bidding window. Buyers bid in GNOT (ugnot). The realm holds
every bid in escrow and settles in two stages:

1. **Bidding** — anyone can bid (minimum +5% over the standing bid).
   Outbid bidders can pull their refund in full, at any time, no fee.
   A bid in the last stretch extends the auction (anti-snipe), capped
   so an auction can at most double in length.
2. **Close** — anyone can close the lot once bidding ends. No bids, or
   high bid below reserve, closes with no winner (standing bid
   refunded). Otherwise the winner is set and the **ship deadline**
   starts — but the payment stays locked.
3. **Ship** — the seller marks the lot shipped (with a resi / courier
   note) before the ship deadline. This starts the **receipt
   deadline**.
4. **Confirm** — the buyer confirms receipt. Only then does the payment
   move to the seller's claimable balance. The seller pulls it with
   `Claim` / `ClaimAll`.

The two timeouts close the loop without a judge:

- **Seller never ships** → after the ship deadline the winner calls
  `ClaimRefund` and is refunded **in full**.
- **Buyer never confirms** → after the receipt deadline the seller
  calls `ClaimProceeds` and is paid **in full**.

There is **no protocol fee and no admin**: the realm takes nothing,
nobody can change its rules, and nobody can cancel a lot once a bid
stands. The core invariant is conservation — at every moment,
`realm balance == locked standing bids + claimable balances` — and it
is checked by the tests at every step of every scenario.

## What this is not

The realm settles **payment** and records the **winner**. It cannot
verify the physical beans. A buyer who confirms receipt without
checking the beans has no recourse in v1 — there is no dispute or
judge role (a deliberate scope cut; see the design brief). A seller
who ships late but before the deadline still gets paid in full; the
deadline, not the speed, is the guarantee. Delivery itself happens
off-chain (courier + resi note, recorded on-chain).

## Prior art, honestly credited

The generic English auction realm on Onyx
(`gno.land/r/g1ut6uspuh73e02yauxpmyt8g3wwddaq8utagvm3/auction`) proved
the escrow + pull-refund + anti-snipe pattern. This realm keeps that
pattern and adds what it deliberately omits: **structured coffee
lots** (instead of a 200-character free-text description) and
**two-stage delivery settlement** (payment releases only on shipment +
buyer confirmation, or on timeout). No protocol fee, no admin.

## Realm functions

| Function | Who / when |
|---|---|
| `CreateLot(name, origin, village, altitudeM, varietal, process, weightGrams, cuppingScore, harvestYear, reservePrice, durationBlocks, antiSnipeBlocks, shipWindow, receiptWindow)` | Anyone; returns the lot id |
| `Bid(lotID)` | Any user (direct `maketx call` only); amount is the ugnot sent with the call |
| `CancelLot(lotID)` | Seller only, only while open and before the first bid |
| `CloseLot(lotID)` | Anyone, once bidding ended |
| `MarkShipped(lotID, trackingNote)` | Seller only, in `awaiting_shipment`, before the ship deadline |
| `ConfirmReceipt(lotID)` | Winner only, in `awaiting_receipt` |
| `ClaimRefund(lotID)` | Winner only, in `awaiting_shipment`, after the ship deadline |
| `ClaimProceeds(lotID)` | Seller only, in `awaiting_receipt`, after the receipt deadline |
| `Claim(amount)` / `ClaimAll()` | Anyone, pulls their own claimable balance |
| `GetLot(lotID)` / `ListLots()` / `LotsBySeller(seller)` / `ClaimableOf(addr)` / `MinNextBid(lotID)` | Read-only views |
| `Render(path)` | Web view (Bahasa Indonesia): home, `/lot/<id>`, `/seller/<addr>` |

Lot states: `open → closed` (no winner) · `open → awaiting_shipment →
awaiting_receipt → settled` · `awaiting_shipment → refunded` ·
`open → cancelled`.

Creation bounds (all validated): name 1–100 chars; origin 1–100;
village 1–50; altitude 0–4000 m; varietal `arabika` | `robusta`;
process `washed` | `natural` | `honey`; weight 100–100,000 g;
cupping 0 (ungraded) or 50–100; harvest year 2020–2026; reserve 0 or
≥ 1000 ugnot; duration 10–7,500,000 blocks; anti-snipe 0–duration;
ship/receipt windows 0 (= default 43,200 blocks, ~3 days) or ≥ 10.
Max 50 lots per seller, ever (terminal lots do not free the slot).

## Demo lots (from the design brief)

| Lot | Varietal / process | Weight | Cupping | Reserve |
|---|---|---|---|---|
| Arabika Kledung Natural 10kg | arabika / natural | 10 kg | 86 | 2 GNOT |
| Robusta Wonokerso Washed 25kg | robusta / washed | 25 kg | 84 | 3 GNOT |
| Arabika Ngadirejo Honey 50kg | arabika / honey | 50 kg | 80 | 1 GNOT |

1 GNOT = 1,000,000 ugnot.

## Run it locally

```bash
# Install gno v1.8.0 (Linux amd64)
curl -fsSL https://raw.githubusercontent.com/gnolang/gno/master/misc/install.sh | sh -s -- --version v1.8.0
export PATH="$PATH:$HOME/.gno/bin"
export GNOROOT="$HOME/.gno/src"   # source tree, see below

# Tests (22 unit tests + 1 end-to-end filetest, all green)
cd r/lelangkopi
gno test -v .

# Local demo node (gnoweb at http://127.0.0.1:8888/r/dev/lelangkopi)
cd ../..
./scripts/demo-local.sh
```

`gno test` needs the v1.8.0 source tree at `$GNOROOT` because the
prebuilt install has no source (the brief's known gotcha). Download
it once:

```bash
curl -fsSL https://github.com/gnolang/gno/archive/refs/tags/v1.8.0.tar.gz \
  | tar xz -C "$HOME/.gno" && mv "$HOME/.gno/gno-1.8.0" "$HOME/.gno/src"
```

The realm imports three `gno.land/p/nt/...` helper packages
(`ufmt`, `uassert`, `testutils`) and the `sanitize` package for
`Render`. On a machine with network access they resolve from the
chain; on this offline VM they resolve from the local module cache.
`devdeps/` (in the parent workspace, not in this repo) holds vendored
copies for reference only — it is **not** part of the submission.

## Deploy to the Onyx testnet

```bash
# 1. Fund your testnet key from https://faucet.gno.land (hCaptcha).
# 2. Deploy (rewrites the module path to your realm address):
./scripts/deploy-testnet.sh <your-gnokey-name>
```

The script deploys `r/lelangkopi` as
`gno.land/r/<your-g1-address>/lelangkopi` on chain `onyx-1`
(RPC `https://rpc.onyx.testnets.gno.land:443`). After deploy, verify
with the read-only calls in the script's output, then submit the
repo + demo video on DoraHacks.

## Layout

```
README.md                  this file
BUILD-LOG.md               dated evidence log
r/lelangkopi/
  gnomod.toml              module gno.land/r/dev/lelangkopi (local name)
  lelangkopi.gno           the realm (state machine + settlement)
  render.gno               Render — Bahasa Indonesia web view
  lelangkopi_test.gno      22 unit tests (incl. conservation checks)
  filetests/
    z_0_filetest.gno       end-to-end golden test (happy path + refund)
scripts/
  demo-local.sh            gnodev local demo (read-only checks + tx commands)
  deploy-testnet.sh        deploy to Onyx testnet (does not run by itself)
  demo-testnet.sh          3-lot demo on Onyx (creates lots — run once only)
  resume-settle.sh         settle-only steps for demo lots 1–3
```

## Status

- 7 Dec 2026: realm built, `gno test` 22/22 unit + 1/1 filetest green.
- 8 Dec 2026: deployed to the Onyx testnet, realm live at
  https://onyx.testnets.gno.land/r/g1qg98dqy967f0y3jctfajafmps0p6ctywa8lhts/lelangkopi
- 11 Dec 2026: 3-lot demo bidding ran on testnet — LOT-1 Kledung
  4 GNOT / 5 bids, LOT-2 Wonokerso 0 bids, LOT-3 Ngadirejo 1 GNOT /
  1 bid.
- 14 Dec 2026: settlement completed on-chain via
  `scripts/resume-settle.sh` — LOT-1 settled end-to-end (ship with
  courier note → buyer confirm → seller paid 4 GNOT, all outbid
  refunds claimed), LOT-2 closed with no winner, LOT-3 refunded in
  full to the winner (seller never shipped). All three paths —
  settled, no-winner, refunded — are live on the realm page above.
- Demo video (2:24): https://youtu.be/VC4tZDU3-ag
