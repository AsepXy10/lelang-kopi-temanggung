package lelangkopi

import (
	"chain"
	"chain/banker"
	"strings"
	"testing"

	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
)

var realmAddr = chain.PackageAddress("gno.land/r/dev/lelangkopi")

// --- test helpers ---
//
// FRAME RULE (verified by probe, gno v1.8.0): testing.SetRealm sets the
// realm for the CURRENT FRAME only. A crossing call must therefore happen
// in the same function body as its SetRealm — or inside a helper that
// does both. Calling SetRealm in a helper and the realm function in the
// caller silently uses the wrong caller (the test package realm).
// Every helper below does SetRealm + call together. View functions
// (GetLot/ListLots/LotsBySeller/ClaimableOf/MinNextBid) and CloseLot do
// not read Previous(), so they may be called directly in a test body.
//
// TYPE RULE: uassert.Equal requires EXACT type match — int vs int64
// fails ("different types"), and named string types like Status are
// "unsupported". Use eq64 for int64 values and uassert.True with ==
// for Status.

// resetTestState wipes realm state between tests. gno test runs all tests
// in one machine, so state persists across tests unless reset (same
// pattern as the atomicswap reference tests). Called at the START of
// every test (a defer would leave the FIRST test unreset, at the
// framework's default height).
func resetTestState() {
	nextLotID = 1
	lots = make(map[int64]*Lot)
	claimable = make(map[address]int64)
	sellerLotCount = make(map[address]int64)
	sellerSettled = make(map[address]int64)
	sellerRefunded = make(map[address]int64)
	testing.SetHeight(100)
}

// eq64 asserts two int64 values are equal (untyped constants adapt to
// the int64 parameters, which uassert.Equal's `any` parameters do not).
func eq64(t *testing.T, want, got int64) {
	uassert.Equal(t, want, got)
}

// lotParams bundles CreateLot's parameters for readable test calls.
type lotParams struct {
	name, origin, village string
	altitudeM             int64
	varietal, process     string
	weightGrams           int64
	cuppingScore          int64
	harvestYear           int64
	reservePrice          int64
	durationBlocks        int64
	antiSnipeBlocks       int64
	shipWindow            int64
	receiptWindow         int64
}

// validParams returns the demo lot from the design brief:
// Arabika Kledung Natural 10kg, cupping 86, reserve 2 GNOT,
// duration 60 blocks, anti-snipe 10, ship/receipt windows 30.
func validParams() lotParams {
	return lotParams{
		name: "Arabika Kledung Natural 10kg", origin: "Temanggung, Jawa Tengah",
		village: "Kledung", altitudeM: 1400, varietal: "arabika", process: "natural",
		weightGrams: 10000, cuppingScore: 86, harvestYear: 2026,
		reservePrice: 2000000, durationBlocks: 60, antiSnipeBlocks: 10,
		shipWindow: 30, receiptWindow: 30,
	}
}

// createLotAs creates a lot as the given seller and returns its id.
func createLotAs(cur realm, seller address, p lotParams) int64 {
	testing.SetRealm(testing.NewUserRealm(seller))
	return CreateLot(cross(cur), p.name, p.origin, p.village, p.altitudeM,
		p.varietal, p.process, p.weightGrams, p.cuppingScore, p.harvestYear,
		p.reservePrice, p.durationBlocks, p.antiSnipeBlocks, p.shipWindow, p.receiptWindow)
}

// bidAs places a bid as the given bidder. NOTE: testing.SetOriginSend
// does NOT credit the realm's bank balance (verified by probe), so the
// helper mints the same amount to the realm to simulate the -send
// landing there — otherwise Claim payouts would have no funds to send.
func bidAs(cur realm, lotID int64, bidder address, amount int64) {
	testing.SetRealm(testing.NewUserRealm(bidder))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: amount}})
	testing.IssueCoins(realmAddr, chain.Coins{{Denom: "ugnot", Amount: amount}})
	Bid(cross(cur), lotID)
}

// cancelAs cancels a lot as the given caller.
func cancelAs(cur realm, lotID int64, caller address) {
	testing.SetRealm(testing.NewUserRealm(caller))
	CancelLot(cross(cur), lotID)
}

// shipAs marks a lot shipped as the given caller, with a tracking note.
func shipAs(cur realm, lotID int64, caller address, note string) {
	testing.SetRealm(testing.NewUserRealm(caller))
	MarkShipped(cross(cur), lotID, note)
}

// confirmAs confirms receipt as the given caller.
func confirmAs(cur realm, lotID int64, caller address) {
	testing.SetRealm(testing.NewUserRealm(caller))
	ConfirmReceipt(cross(cur), lotID)
}

// refundAs claims a full refund as the given caller.
func refundAs(cur realm, lotID int64, caller address) {
	testing.SetRealm(testing.NewUserRealm(caller))
	ClaimRefund(cross(cur), lotID)
}

// proceedsAs claims the escrowed payment as the given caller
// (auto-release after the receipt deadline).
func proceedsAs(cur realm, lotID int64, caller address) {
	testing.SetRealm(testing.NewUserRealm(caller))
	ClaimProceeds(cross(cur), lotID)
}

// claimAs claims amount ugnot as the given caller.
func claimAs(cur realm, amount int64, caller address) {
	testing.SetRealm(testing.NewUserRealm(caller))
	Claim(cross(cur), amount)
}

// claimAllAs claims the caller's whole claimable balance.
func claimAllAs(cur realm, caller address) {
	testing.SetRealm(testing.NewUserRealm(caller))
	ClaimAll(cross(cur))
}

// realmBalance returns this realm's ugnot balance.
func realmBalance() int64 {
	return banker.NewReadonlyBanker().GetCoin(realmAddr, "ugnot")
}

// balanceOf returns an address's ugnot balance.
func balanceOf(a address) int64 {
	return banker.NewReadonlyBanker().GetCoin(a, "ugnot")
}

// checkConservation asserts the core invariant: every ugnot that entered
// the realm since the test started is either locked as a standing bid or
// sitting in a claimable balance. startBal is the realm balance captured
// right after reset (funds from earlier tests may linger).
func checkConservation(t *testing.T, startBal int64) {
	eq64(t, lockedTotal()+claimableTotal(), realmBalance()-startBal)
}

// --- CreateLot ---

func TestCreateLot_Valid(cur realm, t *testing.T) {
	resetTestState()
	seller := testutils.TestAddress("seller")

	lotID := createLotAs(cur, seller, validParams())
	eq64(t, 1, lotID)
	lot := lots[lotID]
	uassert.Equal(t, seller, lot.Seller)
	uassert.Equal(t, "Arabika Kledung Natural 10kg", lot.Name)
	uassert.Equal(t, "Temanggung, Jawa Tengah", lot.Origin)
	uassert.Equal(t, "Kledung", lot.Village)
	eq64(t, 1400, lot.AltitudeM)
	uassert.Equal(t, "arabika", lot.Varietal)
	uassert.Equal(t, "natural", lot.Process)
	eq64(t, 10000, lot.WeightGrams)
	eq64(t, 86, lot.CuppingScore)
	eq64(t, 2026, lot.HarvestYear)
	eq64(t, 2000000, lot.ReservePrice)
	eq64(t, 100, lot.StartHeight)
	eq64(t, 160, lot.EndHeight)
	uassert.True(t, lot.Status == StatusOpen)
	eq64(t, 0, lot.HighBid)
	eq64(t, 0, lot.BidCount)
	eq64(t, 2000000, MinNextBid(cross(cur), lotID))
	eq64(t, 1, sellerLotCount[seller])
}

// expectCreateAbort asserts CreateLot panics with the given message.
func expectCreateAbort(cur realm, t *testing.T, msg string, p lotParams) {
	seller := testutils.TestAddress("seller")
	testing.SetRealm(testing.NewUserRealm(seller))
	uassert.AbortsWithMessage(t, cur, msg, func(cur realm) {
		CreateLot(cur, p.name, p.origin, p.village, p.altitudeM,
			p.varietal, p.process, p.weightGrams, p.cuppingScore, p.harvestYear,
			p.reservePrice, p.durationBlocks, p.antiSnipeBlocks, p.shipWindow, p.receiptWindow)
	})
}

func TestCreateLot_Invalid(cur realm, t *testing.T) {
	resetTestState()

	p := validParams()
	p.name = ""
	expectCreateAbort(cur, t, "CreateLot: name must be 1..100 chars", p)

	p = validParams()
	p.name = strings.Repeat("x", 101)
	expectCreateAbort(cur, t, "CreateLot: name must be 1..100 chars", p)

	p = validParams()
	p.origin = ""
	expectCreateAbort(cur, t, "CreateLot: origin must be 1..100 chars", p)

	p = validParams()
	p.village = ""
	expectCreateAbort(cur, t, "CreateLot: village must be 1..50 chars", p)

	p = validParams()
	p.altitudeM = -1
	expectCreateAbort(cur, t, "CreateLot: altitude must be 0..4000 m", p)

	p = validParams()
	p.varietal = "liberika"
	expectCreateAbort(cur, t, "CreateLot: varietal must be arabika or robusta", p)

	p = validParams()
	p.process = "fermentasi"
	expectCreateAbort(cur, t, "CreateLot: process must be washed, natural or honey", p)

	p = validParams()
	p.weightGrams = 50
	expectCreateAbort(cur, t, "CreateLot: weight must be 100..100000 grams", p)

	p = validParams()
	p.weightGrams = 100001
	expectCreateAbort(cur, t, "CreateLot: weight must be 100..100000 grams", p)

	p = validParams()
	p.cuppingScore = 30
	expectCreateAbort(cur, t, "CreateLot: cupping score must be 0 (ungraded) or 50..100", p)

	p = validParams()
	p.cuppingScore = 101
	expectCreateAbort(cur, t, "CreateLot: cupping score must be 0 (ungraded) or 50..100", p)

	p = validParams()
	p.harvestYear = 2019
	expectCreateAbort(cur, t, "CreateLot: harvest year must be 2020..2026", p)

	p = validParams()
	p.reservePrice = 500
	expectCreateAbort(cur, t, "CreateLot: reserve must be 0 or >= 1000 ugnot", p)

	p = validParams()
	p.durationBlocks = 5
	expectCreateAbort(cur, t, "CreateLot: duration must be 10..7500000 blocks", p)

	p = validParams()
	p.antiSnipeBlocks = 61
	expectCreateAbort(cur, t, "CreateLot: anti-snipe must be 0..duration", p)

	p = validParams()
	p.shipWindow = 5
	expectCreateAbort(cur, t, "CreateLot: ship window must be 0 (default) or >= 10 blocks", p)

	p = validParams()
	p.receiptWindow = 5
	expectCreateAbort(cur, t, "CreateLot: receipt window must be 0 (default) or >= 10 blocks", p)

	// All aborts left no lot behind.
	uassert.Equal(t, 0, len(lots))
	eq64(t, 1, nextLotID)
}

// --- Bid ---

func TestBid_FirstBid(cur realm, t *testing.T) {
	resetTestState()
	startBal := realmBalance()
	seller := testutils.TestAddress("seller")
	buyer := testutils.TestAddress("buyer")

	lotID := createLotAs(cur, seller, validParams())
	bidAs(cur, lotID, buyer, 2000000)

	lot := lots[lotID]
	eq64(t, 2000000, lot.HighBid)
	uassert.Equal(t, buyer, lot.HighBidder)
	eq64(t, 1, lot.BidCount)
	uassert.True(t, lot.Status == StatusOpen)
	eq64(t, 2100000, MinNextBid(cross(cur), lotID))
	checkConservation(t, startBal)
}

func TestBid_MinIncrement(cur realm, t *testing.T) {
	resetTestState()
	seller := testutils.TestAddress("seller")
	buyer1 := testutils.TestAddress("buyer1")
	buyer2 := testutils.TestAddress("buyer2")

	lotID := createLotAs(cur, seller, validParams())
	bidAs(cur, lotID, buyer1, 2000000)

	// Below +5% (2,100,000) aborts.
	testing.SetRealm(testing.NewUserRealm(buyer2))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: 2050000}})
	uassert.AbortsContains(t, cur, "minimum next bid is 2100000 ugnot", func(cur realm) {
		Bid(cur, lotID)
	})

	// Exactly +5% succeeds.
	bidAs(cur, lotID, buyer2, 2100000)
	eq64(t, 2100000, lots[lotID].HighBid)
	eq64(t, 2205000, MinNextBid(cross(cur), lotID))

	// Exactly +5% again succeeds.
	bidAs(cur, lotID, buyer1, 2205000)
	eq64(t, 2205000, lots[lotID].HighBid)
}

func TestBid_SellerCannotBid(cur realm, t *testing.T) {
	resetTestState()
	seller := testutils.TestAddress("seller")

	lotID := createLotAs(cur, seller, validParams())
	testing.SetRealm(testing.NewUserRealm(seller))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: 2000000}})
	uassert.AbortsWithMessage(t, cur, "Bid: seller cannot bid on own lot", func(cur realm) {
		Bid(cur, lotID)
	})
}

func TestBid_WrongDenomOrMultiCoin(cur realm, t *testing.T) {
	resetTestState()
	seller := testutils.TestAddress("seller")
	buyer := testutils.TestAddress("buyer")

	lotID := createLotAs(cur, seller, validParams())

	// Foreign denom aborts.
	testing.SetRealm(testing.NewUserRealm(buyer))
	testing.SetOriginSend(chain.Coins{{Denom: "uatom", Amount: 2000000}})
	uassert.AbortsWithMessage(t, cur, "Bid: send exactly one coin type (ugnot)", func(cur realm) {
		Bid(cur, lotID)
	})

	// Two coin types aborts.
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: 2000000}, {Denom: "uatom", Amount: 1}})
	uassert.AbortsWithMessage(t, cur, "Bid: send exactly one coin type (ugnot)", func(cur realm) {
		Bid(cur, lotID)
	})

	// No send at all aborts (len 0).
	testing.SetOriginSend(chain.Coins{})
	uassert.AbortsWithMessage(t, cur, "Bid: send exactly one coin type (ugnot)", func(cur realm) {
		Bid(cur, lotID)
	})
	eq64(t, 0, lots[lotID].BidCount)
}

func TestBid_NotUserCall(cur realm, t *testing.T) {
	resetTestState()
	seller := testutils.TestAddress("seller")

	lotID := createLotAs(cur, seller, validParams())
	// A code realm (e.g. a helper contract calling Bid for someone) must
	// be rejected: OriginSend would be meaningless there.
	testing.SetRealm(testing.NewCodeRealm("gno.land/r/attacker"))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: 2000000}})
	uassert.AbortsWithMessage(t, cur, "Bid: only direct user calls (maketx call) accepted", func(cur realm) {
		Bid(cur, lotID)
	})
}

func TestBid_AfterEnd(cur realm, t *testing.T) {
	resetTestState()
	seller := testutils.TestAddress("seller")
	buyer := testutils.TestAddress("buyer")

	// Anti-snipe disabled for this test so the end is a hard deadline.
	p := validParams()
	p.antiSnipeBlocks = 0
	lotID := createLotAs(cur, seller, p)
	// Last valid block: 159 (EndHeight 160).
	testing.SetHeight(159)
	bidAs(cur, lotID, buyer, 2000000)
	eq64(t, 1, lots[lotID].BidCount)

	// At EndHeight bidding is over. (Note: with the default anti-snipe
	// window the 159 bid would have extended the end; this lot has
	// anti-snipe 0, covered separately in TestBid_AntiSnipe.)
	testing.SetHeight(160)
	testing.SetRealm(testing.NewUserRealm(buyer))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: 3000000}})
	uassert.AbortsWithMessage(t, cur, "Bid: bidding has ended", func(cur realm) {
		Bid(cur, lotID)
	})
}

func TestBid_AntiSnipe(cur realm, t *testing.T) {
	resetTestState()
	seller := testutils.TestAddress("seller")
	buyer1 := testutils.TestAddress("buyer1")
	buyer2 := testutils.TestAddress("buyer2")

	// Duration 20, anti-snipe 10, start 100 -> end 120, cap 140.
	p := validParams()
	p.durationBlocks = 20
	p.antiSnipeBlocks = 10
	lotID := createLotAs(cur, seller, p)
	eq64(t, 120, lots[lotID].EndHeight)

	heights := []int64{115, 120, 125, 130, 135}
	wantEnds := []int64{125, 130, 135, 140, 140}
	amounts := []int64{2000000, 2500000, 3000000, 3500000, 4000000}
	bidders := []address{buyer1, buyer2, buyer1, buyer2, buyer1}
	for i := range heights {
		testing.SetHeight(heights[i])
		bidAs(cur, lotID, bidders[i], amounts[i])
		eq64(t, wantEnds[i], lots[lotID].EndHeight)
	}
	// The last bid at 135 could not extend past the cap of 140.
	eq64(t, 140, lots[lotID].EndHeight)
	eq64(t, 5, lots[lotID].BidCount)
}

func TestBid_OutbidRefundClaimable(cur realm, t *testing.T) {
	resetTestState()
	startBal := realmBalance()
	seller := testutils.TestAddress("seller")
	buyer1 := testutils.TestAddress("buyer1")
	buyer2 := testutils.TestAddress("buyer2")

	lotID := createLotAs(cur, seller, validParams())
	bidAs(cur, lotID, buyer1, 2000000)
	bidAs(cur, lotID, buyer2, 3000000)

	// Outbid bidder's full bid is pull-claimable immediately.
	eq64(t, 2000000, ClaimableOf(cross(cur), buyer1))
	eq64(t, 0, ClaimableOf(cross(cur), buyer2))
	checkConservation(t, startBal)

	// Pull it: buyer1 gets their 2 GNOT back, in full.
	before := balanceOf(buyer1)
	claimAllAs(cur, buyer1)
	eq64(t, 0, ClaimableOf(cross(cur), buyer1))
	eq64(t, before+2000000, balanceOf(buyer1))
	checkConservation(t, startBal)
}

// --- CancelLot ---

func TestCancelLot(cur realm, t *testing.T) {
	resetTestState()
	seller := testutils.TestAddress("seller")
	other := testutils.TestAddress("other")
	buyer := testutils.TestAddress("buyer")

	// Non-seller cannot cancel.
	lotID := createLotAs(cur, seller, validParams())
	testing.SetRealm(testing.NewUserRealm(other))
	uassert.AbortsWithMessage(t, cur, "CancelLot: only the seller", func(cur realm) {
		CancelLot(cur, lotID)
	})

	// Seller cancels a lot with no bids.
	cancelAs(cur, lotID, seller)
	uassert.True(t, lots[lotID].Status == StatusCancelled)

	// Bidding on a cancelled lot aborts; cancelling again aborts.
	testing.SetRealm(testing.NewUserRealm(buyer))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: 2000000}})
	uassert.AbortsWithMessage(t, cur, "Bid: lot is not open", func(cur realm) {
		Bid(cur, lotID)
	})
	testing.SetRealm(testing.NewUserRealm(seller))
	uassert.AbortsWithMessage(t, cur, "CancelLot: lot is not open", func(cur realm) {
		CancelLot(cur, lotID)
	})

	// A lot with a bid cannot be cancelled.
	lotID2 := createLotAs(cur, seller, validParams())
	bidAs(cur, lotID2, buyer, 2000000)
	testing.SetRealm(testing.NewUserRealm(seller))
	uassert.AbortsWithMessage(t, cur, "CancelLot: cannot cancel after the first bid", func(cur realm) {
		CancelLot(cur, lotID2)
	})
}

// --- CloseLot ---

func TestCloseLot_NoBids(cur realm, t *testing.T) {
	resetTestState()
	startBal := realmBalance()
	seller := testutils.TestAddress("seller")

	lotID := createLotAs(cur, seller, validParams())
	testing.SetHeight(200)
	CloseLot(cross(cur), lotID)
	uassert.True(t, lots[lotID].Status == StatusClosed)
	eq64(t, 0, claimableTotal())
	checkConservation(t, startBal)
}

func TestCloseLot_Winner(cur realm, t *testing.T) {
	resetTestState()
	startBal := realmBalance()
	seller := testutils.TestAddress("seller")
	buyer := testutils.TestAddress("buyer")

	lotID := createLotAs(cur, seller, validParams())
	bidAs(cur, lotID, buyer, 2000000)
	testing.SetHeight(170)
	CloseLot(cross(cur), lotID)

	lot := lots[lotID]
	uassert.True(t, lot.Status == StatusAwaitingShipment)
	uassert.Equal(t, buyer, lot.Winner)
	eq64(t, 200, lot.ShipDeadline) // 170 + ship window 30
	checkConservation(t, startBal) // payment still locked
}

func TestCloseLot_TooEarly(cur realm, t *testing.T) {
	resetTestState()
	seller := testutils.TestAddress("seller")

	lotID := createLotAs(cur, seller, validParams())
	uassert.AbortsWithMessage(t, cur, "CloseLot: bidding has not ended", func(cur realm) {
		CloseLot(cur, lotID)
	})
}

// --- Delivery settlement: happy path ---

func TestMarkShipped_ConfirmReceipt(cur realm, t *testing.T) {
	resetTestState()
	startBal := realmBalance()
	seller := testutils.TestAddress("seller")
	buyer := testutils.TestAddress("buyer")

	lotID := createLotAs(cur, seller, validParams())
	bidAs(cur, lotID, buyer, 2000000)
	testing.SetHeight(170)
	CloseLot(cross(cur), lotID)

	// Only the seller can mark shipped.
	testing.SetRealm(testing.NewUserRealm(buyer))
	uassert.AbortsWithMessage(t, cur, "MarkShipped: only the seller", func(cur realm) {
		MarkShipped(cur, lotID, "JNE REG 1234567890")
	})

	// Seller ships with a resi note.
	testing.SetHeight(175)
	shipAs(cur, lotID, seller, "JNE REG 1234567890")
	lot := lots[lotID]
	uassert.True(t, lot.Status == StatusAwaitingReceipt)
	uassert.Equal(t, "JNE REG 1234567890", lot.TrackingNote)
	eq64(t, 205, lot.ReceiptDeadline) // 175 + receipt window 30
	checkConservation(t, startBal)

	// Only the winner can confirm receipt.
	testing.SetRealm(testing.NewUserRealm(seller))
	uassert.AbortsWithMessage(t, cur, "ConfirmReceipt: only the winner", func(cur realm) {
		ConfirmReceipt(cur, lotID)
	})

	// Buyer confirms: payment moves to the seller's claimable balance.
	testing.SetHeight(180)
	confirmAs(cur, lotID, buyer)
	uassert.True(t, lots[lotID].Status == StatusSettled)
	eq64(t, 2000000, ClaimableOf(cross(cur), seller))
	eq64(t, 1, sellerSettled[seller])
	checkConservation(t, startBal)

	// Seller pulls the proceeds.
	before := balanceOf(seller)
	claimAllAs(cur, seller)
	eq64(t, 0, ClaimableOf(cross(cur), seller))
	eq64(t, before+2000000, balanceOf(seller))
	checkConservation(t, startBal) // everything paid out: delta 0
}

// TestMarkShipped_AtDeadline pins the inclusive-deadline boundary:
// shipping exactly at ShipDeadline is still allowed.
func TestMarkShipped_AtDeadline(cur realm, t *testing.T) {
	resetTestState()
	seller := testutils.TestAddress("seller")
	buyer := testutils.TestAddress("buyer")

	lotID := createLotAs(cur, seller, validParams())
	bidAs(cur, lotID, buyer, 2000000)
	testing.SetHeight(170)
	CloseLot(cross(cur), lotID) // ShipDeadline 200

	testing.SetHeight(200)
	shipAs(cur, lotID, seller, "JNE tepat waktu")
	uassert.True(t, lots[lotID].Status == StatusAwaitingReceipt)
	eq64(t, 230, lots[lotID].ReceiptDeadline) // 200 + 30
}

// --- Delivery settlement: seller never ships ---

func TestClaimRefund_SellerNeverShips(cur realm, t *testing.T) {
	resetTestState()
	startBal := realmBalance()
	seller := testutils.TestAddress("seller")
	buyer := testutils.TestAddress("buyer")

	lotID := createLotAs(cur, seller, validParams())
	bidAs(cur, lotID, buyer, 2000000)
	testing.SetHeight(170)
	CloseLot(cross(cur), lotID) // ShipDeadline 200

	// At the deadline itself the refund is not available yet...
	testing.SetHeight(200)
	testing.SetRealm(testing.NewUserRealm(buyer))
	uassert.AbortsWithMessage(t, cur, "ClaimRefund: ship deadline has not passed", func(cur realm) {
		ClaimRefund(cur, lotID)
	})

	// ...and after the deadline the seller can no longer ship.
	testing.SetHeight(201)
	testing.SetRealm(testing.NewUserRealm(seller))
	uassert.AbortsWithMessage(t, cur, "MarkShipped: ship deadline passed", func(cur realm) {
		MarkShipped(cur, lotID, "too late")
	})

	// Winner is refunded in full.
	refundAs(cur, lotID, buyer)
	uassert.True(t, lots[lotID].Status == StatusRefunded)
	eq64(t, 2000000, ClaimableOf(cross(cur), buyer))
	eq64(t, 1, sellerRefunded[seller])
	checkConservation(t, startBal)

	before := balanceOf(buyer)
	claimAllAs(cur, buyer)
	eq64(t, 0, ClaimableOf(cross(cur), buyer))
	eq64(t, before+2000000, balanceOf(buyer))
	checkConservation(t, startBal)
}

// --- Delivery settlement: buyer never confirms ---

func TestClaimProceeds_BuyerNeverConfirms(cur realm, t *testing.T) {
	resetTestState()
	startBal := realmBalance()
	seller := testutils.TestAddress("seller")
	buyer := testutils.TestAddress("buyer")

	lotID := createLotAs(cur, seller, validParams())
	bidAs(cur, lotID, buyer, 2000000)
	testing.SetHeight(170)
	CloseLot(cross(cur), lotID)
	testing.SetHeight(175)
	shipAs(cur, lotID, seller, "JNE REG 1234567890") // ReceiptDeadline 205

	// At the deadline the proceeds are not releasable yet.
	testing.SetHeight(205)
	testing.SetRealm(testing.NewUserRealm(seller))
	uassert.AbortsWithMessage(t, cur, "ClaimProceeds: receipt deadline has not passed", func(cur realm) {
		ClaimProceeds(cur, lotID)
	})

	// After the deadline the seller auto-releases the payment.
	testing.SetHeight(206)
	proceedsAs(cur, lotID, seller)
	uassert.True(t, lots[lotID].Status == StatusSettled)
	eq64(t, 2000000, ClaimableOf(cross(cur), seller))
	eq64(t, 1, sellerSettled[seller])
	checkConservation(t, startBal)

	// The lot is settled: the buyer's late confirmation now aborts.
	testing.SetRealm(testing.NewUserRealm(buyer))
	uassert.AbortsWithMessage(t, cur, "ConfirmReceipt: lot is not awaiting receipt", func(cur realm) {
		ConfirmReceipt(cur, lotID)
	})
}

// --- Claim / ClaimAll ---

func TestClaim_PartialAndErrors(cur realm, t *testing.T) {
	resetTestState()
	seller := testutils.TestAddress("seller")
	buyer1 := testutils.TestAddress("buyer1")
	buyer2 := testutils.TestAddress("buyer2")

	lotID := createLotAs(cur, seller, validParams())
	bidAs(cur, lotID, buyer1, 2000000)
	bidAs(cur, lotID, buyer2, 3000000)
	eq64(t, 2000000, ClaimableOf(cross(cur), buyer1))

	// Partial claim works.
	before := balanceOf(buyer1)
	claimAs(cur, 500000, buyer1)
	eq64(t, 1500000, ClaimableOf(cross(cur), buyer1))
	eq64(t, before+500000, balanceOf(buyer1))

	// Over-claim and zero-claim abort.
	testing.SetRealm(testing.NewUserRealm(buyer1))
	uassert.AbortsWithMessage(t, cur, "Claim: amount exceeds claimable balance", func(cur realm) {
		Claim(cur, 2000000)
	})
	uassert.AbortsWithMessage(t, cur, "Claim: amount must be positive", func(cur realm) {
		Claim(cur, 0)
	})

	// ClaimAll pays the rest; a second ClaimAll aborts.
	claimAllAs(cur, buyer1)
	eq64(t, 0, ClaimableOf(cross(cur), buyer1))
	testing.SetRealm(testing.NewUserRealm(buyer1))
	uassert.AbortsWithMessage(t, cur, "ClaimAll: nothing claimable", func(cur realm) {
		ClaimAll(cur)
	})
}

// --- Conservation across a multi-lot scenario ---

func TestConservation_MultiLot(cur realm, t *testing.T) {
	resetTestState()
	startBal := realmBalance()
	seller := testutils.TestAddress("seller")
	buyer1 := testutils.TestAddress("buyer1")
	buyer2 := testutils.TestAddress("buyer2")

	// Two lots.
	lot1 := createLotAs(cur, seller, validParams())
	p2 := validParams()
	p2.name = "Robusta Wonokerso Washed 25kg"
	p2.varietal = "robusta"
	p2.process = "washed"
	p2.weightGrams = 25000
	p2.cuppingScore = 84
	p2.reservePrice = 3000000
	lot2 := createLotAs(cur, seller, p2)
	uassert.Equal(t, 2, len(lots))

	// Bidding war on lot 1, single bid on lot 2.
	bidAs(cur, lot1, buyer1, 2000000)
	bidAs(cur, lot1, buyer2, 2500000) // buyer1 now claimable 2,000,000
	bidAs(cur, lot2, buyer1, 3000000)
	checkConservation(t, startBal) // locked 5,500,000 + claimable 2,000,000

	// Close lot 1 (winner buyer2), lot 2 ends with a bid too.
	testing.SetHeight(170)
	CloseLot(cross(cur), lot1)
	CloseLot(cross(cur), lot2)
	checkConservation(t, startBal)

	// Lot 1: ship + confirm -> seller claimable 2,500,000.
	testing.SetHeight(175)
	shipAs(cur, lot1, seller, "JNE 1")
	confirmAs(cur, lot1, buyer2)
	// Lot 2: seller never ships -> buyer1 refunded in full.
	testing.SetHeight(201)
	refundAs(cur, lot2, buyer1)
	checkConservation(t, startBal)

	// Everyone pulls their claimable balance; the realm ends empty.
	claimAllAs(cur, seller) // 2,500,000 proceeds
	claimAllAs(cur, buyer1) // 2,000,000 outbid refund + 3,000,000 lot-2 refund
	eq64(t, 0, ClaimableOf(cross(cur), seller))
	eq64(t, 0, ClaimableOf(cross(cur), buyer1))
	eq64(t, 0, ClaimableOf(cross(cur), buyer2))
	checkConservation(t, startBal)
	eq64(t, 0, realmBalance()-startBal)
}

// --- View functions + Render ---

func TestViewFunctions(cur realm, t *testing.T) {
	resetTestState()
	seller := testutils.TestAddress("seller")
	buyer := testutils.TestAddress("buyer")

	lotID := createLotAs(cur, seller, validParams())
	eq64(t, 2000000, MinNextBid(cross(cur), lotID))
	eq64(t, 0, ClaimableOf(cross(cur), buyer))

	bidAs(cur, lotID, buyer, 2000000)
	eq64(t, 2100000, MinNextBid(cross(cur), lotID))

	summary := GetLot(cross(cur), lotID)
	uassert.True(t, strings.Contains(summary, "Arabika Kledung Natural 10kg"))
	uassert.True(t, strings.Contains(summary, "Temanggung, Jawa Tengah"))
	uassert.True(t, strings.Contains(summary, "open"))
	uassert.True(t, strings.Contains(summary, "2000000"))

	list := ListLots(cross(cur))
	uassert.True(t, strings.Contains(list, "#1 Arabika Kledung Natural 10kg"))

	etalase := LotsBySeller(cross(cur), seller)
	uassert.True(t, strings.Contains(etalase, "Etalase"))
	uassert.True(t, strings.Contains(etalase, "#1 Arabika Kledung Natural 10kg"))
}

func TestRender(cur realm, t *testing.T) {
	resetTestState()
	seller := testutils.TestAddress("seller")

	// A lot name carrying a script tag must be neutralised in Render
	// output: sanitize.InlineText backslash-escapes `<` and `>`, so the
	// raw tag never appears, only the escaped literal.
	p := validParams()
	p.name = "<script>alert(1)</script> Kopi"
	lotID := createLotAs(cur, seller, p)

	home := Render("")
	uassert.True(t, strings.Contains(home, "\\<script\\>"))
	uassert.False(t, strings.Contains(home, "<script>alert(1)</script>"))

	detail := Render("lot/1")
	uassert.True(t, strings.Contains(detail, "\\<script\\>"))
	uassert.True(t, strings.Contains(detail, "Temanggung"))

	missing := Render("lot/999")
	uassert.True(t, strings.Contains(missing, "tidak ditemukan"))

	etalase := Render("seller/" + seller.String())
	uassert.True(t, strings.Contains(etalase, "Etalase"))
	uassert.True(t, strings.Contains(etalase, "\\<script\\>"))

	eq64(t, 1, lotID)
}
