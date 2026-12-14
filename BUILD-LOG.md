# BUILD-LOG — Lelang Kopi Temanggung

Dated evidence log. Every entry is something actually run or verified,
with the result. Nothing here is aspirational.

## 2026-12-07 — Toolchain (VM)

- Installed gno **v1.8.0** on the VM via the official installer
  (`misc/install.sh --version v1.8.0`, sha256 verified) into
  `~/.gno/bin`. `gno version` / `gnokey version`: `v1.8.0`.
- Downloaded the v1.8.0 source tree to `~/.gno/src` and set
  `GNOROOT=$HOME/.gno/src` (prebuilt install has no source; `gno test`
  complains about a missing `/__w/gno/gno` path without it — the
  brief's known gotcha, confirmed real).
- The user's PC already has gno v1.8.0 installed the same way
  (verified in the morning session: `gno version: v1.8.0`).

## 2026-12-07 — Workspace module resolution (VM)

- **Problem:** `gno test` tried to download `gno.land/p/nt/...`
  imports from `https://rpc.gno.land:443` and failed with
  `tls: first record does not look like a TLS handshake` (the Go HTTP
  client in the `gno` binary does not use the VM's egress proxy env
  vars; curl reaches the RPC fine).
- **Attempted fix (did NOT work):** vendored copies under
  `~/workspace/gnome-tavern/devdeps/` + empty `gnowork.toml` at the
  workspace root. The `[[replace]]` directives in the realm's
  `gnomod.toml` are **ignored by the `gno test` loader** (it never
  consults `Replace`), and the devdeps layout (`devdeps/p/nt/...`)
  does not match the `gno.land/p/...` path the loader looks for.
- **What actually fixed it:** the local module cache
  (`~/.config/gno/pkg/mod/gno.land/p/nt/{markdown,testutils,uassert,ufmt,...}`)
  already held the packages, so the loader resolved them offline
  without any download. The smoke test passed once the import paths
  were correct.
- **Correction to the devdeps README:** it claims the workspace
  (`gnowork.toml`) resolves the imports — that is unproven/wrong on
  this VM; the mod cache is what resolves them. (README corrected
  7 Dec; devdeps kept for reference only, NOT part of the submission.)
- **Cleanup:** the `[[replace]]` directives were removed from
  `r/lelangkopi/gnomod.toml` (dead weight; they would also have
  blocked `addpkg` on deploy). The placeholder realm + smoke test
  were deleted once the real realm landed.

## 2026-12-07 — Realm written

- `r/lelangkopi/lelangkopi.gno` (realm logic) + `render.gno`
  (Bahasa Indonesia web view), following
  `~/workspace/gnome-tavern/lelang-kopi-design-brief.md` exactly:
  Lot struct with coffee fields, 16 public functions (CreateLot, Bid,
  CancelLot, CloseLot, MarkShipped, ConfirmReceipt, ClaimRefund,
  ClaimProceeds, Claim, ClaimAll, GetLot, ListLots, LotsBySeller,
  ClaimableOf, MinNextBid, Render), state machine
  open → closed / awaiting_shipment → awaiting_receipt → settled /
  refunded / cancelled, no fee, no admin, denom ugnot.
- Payment security per `docs/resources/effective-gno.md`: `Bid`
  requires `cur.Previous().IsUserCall()` (NOT `IsUser()`) + the
  exact-amount rule (`len(OriginSend()) == 1`, denom ugnot) + payouts
  via `banker.NewBanker(BankerTypeRealmSend, cur)`; one balance read
  via `banker.GetCoin(addr, "ugnot")` (not `GetCoins().AmountOf()`).
  Events via `chain.Emit`; Render input via `sanitize.InlineText`.
- **Verified API facts (from v1.8.0 source, not memory):**
  `chain.PackageAddress`, `chain.Coins`, `runtime.ChainHeight`,
  `unsafe.OriginSend`, `testing.SetRealm/NewUserRealm/NewCodeRealm/
  SetOriginSend/IssueCoins/SetHeight`, `uassert.Equal/True/False/
  AbortsWithMessage/AbortsContains`, `testutils.TestAddress`.

## 2026-12-07 — Probes (before the suite)

- **Height:** `testing.SetHeight(100)` drives
  `runtime.ChainHeight()` (100) and `EndHeight = 160` for a
  60-block lot. Confirmed.
- **Payment:** `testing.SetOriginSend` does **NOT** credit the
  realm's bank balance (0 before and after a bid). Tests must fund
  the realm with `testing.IssueCoins(realmAddr, ...)` to simulate the
  `-send` landing — the atomicswap reference pattern. Confirmed.
- **SetRealm frame rule (found by a failing test, then probed):**
  `testing.SetRealm` sets the realm for the **current frame only**.
  Calling it in a helper and the realm function in the caller
  silently uses the wrong caller (the test package realm) — `ClaimAll`
  panicked "nothing claimable" while `claimable[buyer1]` was provably
  2,000,000. Probe: SetRealm inline + direct call → PASS; SetRealm
  via helper + direct call → PANIC. All test helpers now do SetRealm
  + call in the same function body. This is the single most
  likely trap for anyone extending the tests.
- **`uassert.Equal` is type-strict:** `int` vs `int64` fails
  ("different types"); named string types like `Status` are
  "unsupported". Suite uses an `eq64` helper (int64, int64) and
  `uassert.True(t, status == StatusX)`.
- **State persists across tests in one `gno test` run** (same as the
  atomicswap tests): `resetTestState()` is called at the START of
  every test, not as a defer (a defer would leave the first test
  unreset at the framework's default height).
- **`gno test` runs tests in source order; a panic outside
  `AbortsWithMessage` kills the whole run** (seen when ClaimAll
  panicked mid-suite: later tests never ran).

## 2026-12-07 — Test results (final)

```
$ gno test -v .   (r/lelangkopi)
22 unit tests PASS, 0 fail
  TestCreateLot_Valid, TestCreateLot_Invalid (17 invalid-input cases),
  TestBid_FirstBid, TestBid_MinIncrement, TestBid_SellerCannotBid,
  TestBid_WrongDenomOrMultiCoin, TestBid_NotUserCall,
  TestBid_AfterEnd, TestBid_AntiSnipe, TestBid_OutbidRefundClaimable,
  TestCancelLot, TestCloseLot_NoBids, TestCloseLot_Winner,
  TestCloseLot_TooEarly, TestMarkShipped_ConfirmReceipt,
  TestMarkShipped_AtDeadline, TestClaimRefund_SellerNeverShips,
  TestClaimProceeds_BuyerNeverConfirms, TestClaim_PartialAndErrors,
  TestConservation_MultiLot, TestViewFunctions, TestRender
1 filetest PASS (filetests/z_0_filetest.gno — happy path + refund path)
ok . 2.54s
$ gno fmt -diff .   → clean (no diff)
```

- Conservation invariant (`realm balance == locked + claimable`) is
  asserted at every step of TestBid_FirstBid,
  TestBid_OutbidRefundClaimable, TestCloseLot_NoBids,
  TestCloseLot_Winner, TestMarkShipped_ConfirmReceipt,
  TestClaimRefund_SellerNeverShips,
  TestClaimProceeds_BuyerNeverConfirms and
  TestConservation_MultiLot (two lots, ends with realm delta 0).
- Filetest golden output verified by hand: min next bid 2,625,000
  ugnot after a 2.5M bid; seller claimed 2,500,000; rina claimed
  2,000,000 outbid refund; dewi claimed 3,000,000 refund; realm
  balance 0; lot 1 `settled`, lot 2 `refunded`.

## 2026-12-07 — Two test failures, both test bugs (realm correct)

1. **TestBid_AfterEnd** ("func should abort"): the bid at height 159
   legitimately extended the auction via anti-snipe (160−159=1 ≤ 10),
   so bidding at 160 was still open. Fixed the test (anti-snipe 0
   for that lot), not the realm. Anti-snipe is covered separately
   in TestBid_AntiSnipe (ends 125/130/135/140/140, cap enforced).
2. **TestRender** (3× "should be true"): `sanitize.InlineText`
   backslash-escapes `<` (`\<script\>`), it does NOT HTML-escape to
   `&lt;script&gt;`. Fixed the assertions to the real escaping; the
   security property (no raw `<script>` in output) holds.

## 2026-12-07 — Brief discrepancies (design brief vs. implementation)

1. **Brief §5 step 7 contradicts brief §4.3.** §5's demo calls
   `ClaimProceeds` AFTER `ConfirmReceipt` and calls it "the seller
   pulling their claimable balance". But §4.3 defines ClaimProceeds
   as the auto-release path (seller only, `awaiting_receipt`, after
   the receipt deadline) — after ConfirmReceipt the lot is `settled`,
   so ClaimProceeds would panic. **§4.3 wins.** The demo script in
   `scripts/demo-local.sh` uses `ClaimAll` after ConfirmReceipt, and
   reserves ClaimProceeds for the buyer-never-confirms path. (Also:
   the "reserve not met" branch of CloseLot is unreachable through
   Bid — the first bid must already meet max(reserve, MinBid) — kept
   as defensive code, not tested as a live path.)
2. **Brief §4.3 lists the public functions without `ClaimableOf` /
   `MinNextBid` in the prose count ("11 public functions") but the
   table has 16; implemented all 16 from the table.**
3. **Brief says `gno test` needs "GNOROOT quirk — download the
   v1.8.0 source tree and point GNOROOT at it". Confirmed real.**
   (Also: bare `cross` as a realm argument does NOT work in v1.8.0 —
   the filetest must use `cross(cur)` with a `cur` in scope; the
   counter example in the docs shows bare `cross`, which fails
   type-check here.)
4. **Filetests are separate packages:** a filetest must import the
   realm (`"gno.land/r/dev/lelangkopi"`) and call
   `lelangkopi.Bid(cross(cur), ...)` from `func main(cur realm)`;
   same-package filetests do NOT see the realm's declarations.
   Golden output is maintained with `gno test --update-golden-tests`.

## 2026-12-07 — NOT done (out of scope for this task)

- No deploy to Onyx testnet (by design — this task is build + test
  only). `scripts/deploy-testnet.sh` is written but unrun.
- No GitHub repo created; no DoraHacks interaction (the Build form
  is still open in the browser tab, named "Arisan Gnome" — must be
  renamed to "Lelang Kopi Temanggung" at submit time).
- No gnodev demo run yet (scheduled 11 Dec per the brief timeline);
  `scripts/demo-local.sh` is written but unrun.
- No demo video yet (scheduled 14–15 Dec).

## 2026-12-07 — gnoweb 404 on a fresh clone: missing gnowork.toml (NOT a race)

- **Correction:** the 404 on the user's PC was NOT a startup race.
  Reproduced on the VM from a fresh clone of the repo: gnodev comes up,
  but gnoweb answers 404 `package not found ... "invalid package path"`
  for `gno.land/r/dev/lelangkopi`. The loader log says "no workspace
  (gnomod.toml / gnowork.toml) found ... running in discovery mode".
- **Root cause:** in discovery mode the realm's `gno.land/p/nt/...`
  imports (`ufmt/v0`, `markdown/sanitize/v0`) do not resolve, so the
  realm never loads and qrender 404s. The VM's first 200 came from the
  workspace copy, whose PARENT dir holds an (empty) `gnowork.toml`.
- **Fix (verified twice on the VM):** an empty `gnowork.toml` at the
  repo root flips the loader to workspace mode ("workspace detected")
  and the page returns 200 — even with `~/.config/gno/pkg/mod` moved
  aside, so no module cache is needed. Committed as
  `gnowork.toml` in the repo (with an explanatory comment; a bare
  empty file can't be created via the GitHub web editor).
- Also added `sleep 5` in `demo-local.sh` before the gnoweb check:
  gnoweb lags the RPC listener, so the check can still 404 on slow
  starts even with the workspace file in place.

## 2026-12-07 — full tx demo verified end-to-end (VM + author's PC)

- **Demo green twice:** first on the VM (v3), then on the author's PC
  with identical results — CreateLot (height 3, endHeight 13) → Bid
  2 GNOT (height 5, endHeight 15) → Bid 2.5 GNOT (height 7,
  endHeight 17) → CloseLot (winner buyer2, 2.5 GNOT) → MarkShipped
  ("JNE REG 1234567890") → ConfirmReceipt (LotSettled) → ClaimAll
  seller 2,500,000 ugnot → ClaimAll buyer1 refund 2,000,000 ugnot.
  Lot page shows Status: settled, winner buyer2, resi JNE.
  Gas used was identical on both machines (CreateLot 2,942,720;
  Bid 3,570,731 / 3,457,176) — the realm is deterministic.
- **`--broadcast true` breaks every `gnokey maketx` call.** `--broadcast`
  is a boolean flag; `--broadcast true` makes Go flag parsing treat
  "true" as an extra positional argument, so gnokey prints usage and
  exits. Both demo-local.sh and deploy-testnet.sh shipped with this
  bug. Fix: bare `--broadcast`. (Found because every call in the first
  VM test printed only the usage text.)
- **Gas: local calls need ~2.9–3.6M.** The scripts' `--gas-wanted
  2000000` ran out of gas on CreateLot (used 2,941,621) and Bid
  (3,570,731). Use `--gas-wanted 5000000 --gas-fee 2000000ugnot`
  for realm calls. deploy-testnet.sh now uses 10M wanted / 5M fee
  (a package deploy stores ~25KB of source at ~100 ugnot/byte).
- **gnodev local produces NO empty blocks.** Height sat frozen at 2
  for 3+ minutes with no transactions. Successful tx advances the
  chain +2 blocks; failed tx advances +0 (on the author's PC the
  successful buyer1 ClaimAll landed at HEIGHT 9 after the bids ended
  at 7, despite 20 failed CloseLot attempts in between). Consequence:
  a CloseLot retry loop ALONE can never reach EndHeight — pad blocks
  with successful dummy sends (`gnokey maketx send` 1 ugnot) between
  attempts. demo-local.sh now does this (retry loop + send1).
- **Anti-snipe extends EndHeight +10 per late bid.** Each bid inside
  the window moved EndHeight to bidHeight+10 (13 → 15 → 17). CloseLot
  requires `now >= EndHeight` (not strictly greater). The demo uses
  duration 10 blocks and a CloseLot retry loop instead of a fixed wait.
- **gnoweb realm sub-paths use a COLON.** `/r/dev/lelangkopi:lot/1`
  returns 200; the slash form `/r/dev/lelangkopi/lot/1` 404s on the VM
  for a missing lot ("invalid package path"). render.gno's own links
  used the slash form, so they are fixed to the colon form in this
  repo. (On the author's PC the slash form rendered lot 1 fine, so
  the colon form is the safe one everywhere.)
- **gnowork.toml at the repo root BREAKS `gno test` offline.**
  With the file present, `gno test .` fails with `unknown import path
  gno.land/p/onbloc/diff/v0` (workspace mode shadows the module
  cache); with it moved aside, `ok . 4.93s`. There is no
  --no-workspace flag. deploy-testnet.sh now moves the file aside
  for its pre-deploy test run and restores it after. The file must
  stay in the repo (gnodev needs it — see the 404 entry above).
- **gnodev's `_default` key is a genesis account only.** It never
  appears in `gnokey list` (empty output on a fresh machine). The
  demo uses three own keys (seller/buyer1/buyer2, empty passphrase
  for local dev only) prefunded via `gnodev local -add-account
  <name>=100000000ugnot` — the flag accepts key NAMES, no need to
  copy bech32 addresses.
- **Error-reading note:** on an open lot, ConfirmReceipt fails with
  "only the winner" (the winner check runs before the status check,
  and Winner is the zero address while open) — that error means "the
  lot never closed", not "wrong key". ClaimAll on a lot with nothing
  claimable fails "nothing claimable"; outbid refunds are claimable
  even while the lot is still open.

## 2026-12-07 — deploy-testnet.sh test step: workspace mode, NOT move-aside

- The first deploy attempt (old script, `--broadcast true` bug) ran
  its pre-deploy `gno test` in workspace mode (gnowork.toml present)
  on the author's PC and PASSED ("ok 1.97s", nt deps downloaded
  once from the network, then cached).
- The fixed script moved gnowork.toml aside for the test run (the
  VM-only workaround for the offline `gno test` failure) — and the
  test FAILED on the author's PC: the loader tried to DOWNLOAD the
  realm itself ("gno: downloading gno.land/r/dev/lelangkopi") and
  died with "invalid package / package gno.land/r/dev/lelangkopi is
  not available". Without the workspace the test package's import of
  the realm resolves as a remote module, and a local `dev` realm
  does not exist remotely.
- Fix: deploy-testnet.sh runs the tests in workspace mode (gnowork.toml
  stays put). The move-aside workaround stays documented here for the
  VM (offline `gno test` only) — it must NOT be used on the deploy
  machine. Lesson: a workaround proven on one machine (the VM) can
  break the same step on another (the author's PC); the deploy script
  follows the machine it actually runs on.

## 2026-12-07 — deploy addpkg: empty-passphrase keys need --insecure-password-stdin

- Deploy attempt 4 (workspace-mode tests green, staging fine, `y`
  confirmed) failed at the addpkg SIGNING step: after the interactive
  "Enter password" prompt (empty input), gnokey died with "unable to
  sign transaction: unable to sign transaction bytes, unrecognized
  KDF type".
- Root cause: the deploy key (`seller`) was created with an EMPTY
  passphrase via `gnokey add --insecure-password-stdin`. Such a key
  signs fine when the empty password is piped the same way (every
  local demo tx worked), but the interactive password prompt cannot
  sign it. Fix: deploy-testnet.sh now pipes an empty line into
  addpkg with `--insecure-password-stdin` (the [y/N] confirm still
  reads from the terminal — only the signing call uses the pipe).
  Nothing was broadcast and no gas was spent: the failure happened
  before signing, so the deploy simply never happened.

## 2026-12-07 — deploy attempt 5: signing fixed, out of gas at 10M

- The --insecure-password-stdin fix WORKED: no more KDF error, the
  piped empty password signed the tx and it reached simulation.
- New blocker: the addpkg SIMULATION used **35,022,550 gas** against
  the script's 10,000,000 gas-wanted and died "out of gas" (the tool
  itself suggested gas-wanted 36,773,678 = used + 5%). The old
  estimate (storage ~100 ugnot/byte + ~3.6M execution gas) was wrong
  by ~6x — the 25KB of realm source is parsed/compiled on-chain.
- Fix: deploy-testnet.sh now uses --gas-fee 50000000ugnot
  --gas-wanted 50000000 (margin above the measured use, fee ratio
  1 ugnot/gas). Faucet drip was 100 GNOT, so a 50 GNOT worst-case
  fee still leaves room for the demo lots. Nothing was broadcast,
  no gas was spent (simulation failure = no tx).

## 2026-12-08 — deployed to Onyx testnet

- Deploy attempt 6 succeeded 09:26 WIB: addpkg OK, gas used 35,022,550
  (exactly the simulation figure), height 1702517, tx
  `bRvJzYHKNbPgtA5tHnlVe/0Loq5G5zH6FIP9Lv60=`, pkgpath
  `gno.land/r/g1qg98dqy967f0y3jctfajafmps0p6ctywa8lhts/lelangkopi`.
- Realm live and render verified the same morning:
  https://onyx.testnets.gno.land/r/g1qg98dqy967f0y3jctfajafmps0p6ctywa8lhts/lelangkopi
  (Bahasa Indonesia page, no lots yet).

## 2026-12-11 — 3-lot demo bidding on testnet

- Four buyer keys (rina, agus, dewi, budi) funded: rina 100 GNOT and
  agus 100 GNOT from the faucet; the faucet's per-IP limit refused
  dewi and budi after two claims, so the seller sent each 10 GNOT
  (dewi tx `XR5F50rkPzE3zWuw1Iv2VdF3VNXyUT5dYysrK3WD+fs=`, height
  1777491; budi tx `iuWFwMpEtQTxOo91UxmdIp9UI84IqsI0Ki6YJP7m8aU=`,
  height 1777506).
- `scripts/demo-testnet.sh` created the three lots and the bidding
  landed exactly as scripted: LOT-1 Arabika Kledung Natural 10kg —
  five bids (rina 2 → agus 2.5 → dewi 3 → budi 3.5 → rina 4 GNOT);
  LOT-2 Arabika Wonokerso Washed 25kg — no bids; LOT-3 Robusta
  Ngadirejo Honey 50kg — one bid (agus, 1 GNOT). Bid funds stayed
  locked in the realm escrow after bidding ended.
- Settlement was split into `scripts/resume-settle.sh` (settle-only
  steps for lots 1–3: close, ship, confirm, claims, never-ship
  refund) so the demo script never has to be re-run — re-running it
  would create duplicate lots. First settle attempt on 14 Dec
  stopped safely: the seller balance (1.08 GNOT after deploy,
  buyer top-ups and lot creation) could not cover the script's
  5 GNOT per-tx gas fee; rina topped the seller up by 30 GNOT and
  budi by 10 GNOT (his ClaimAll needed the same fee headroom)
  before the settle was re-run.
- Settlement completed 14 Dec 2026 (heights 1845930–1846034):
  LOT-1 CloseLot → MarkShipped (resi "JNE REG JT1234567890") →
  ConfirmReceipt → seller claimed 4 GNOT; outbid refunds claimed
  (agus 2.5, dewi 3, budi 3.5, rina 2 GNOT). LOT-2 closed with no
  winner. LOT-3 closed, seller never shipped, agus claimed a full
  1 GNOT refund after the 30-block ship deadline. Verified on the
  realm lot pages: LOT-1 settled, LOT-2 closed (no winner),
  LOT-3 refunded.
- Demo video published 14 Dec 2026: https://youtu.be/VC4tZDU3-ag
