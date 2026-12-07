// PKGPATH: gno.land/r/dev/lelangkopi/filetests/z_0
package z_0

import (
	"chain"
	"chain/banker"
	"testing"

	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/ufmt/v0"
	"gno.land/r/dev/lelangkopi"
)

var realmAddr = chain.PackageAddress("gno.land/r/dev/lelangkopi")

// End-to-end demo of the full auction lifecycle, as it will run on the
// Onyx testnet: two lots, a bidding war, shipment + confirmation, and a
// seller who never ships (winner refunded in full). Run with:
//   gno test -run "_filetest.gno" .
func main(cur realm) {
	cheskopi := testutils.TestAddress("cheskopi")
	rina := testutils.TestAddress("rina")
	agus := testutils.TestAddress("agus")
	dewi := testutils.TestAddress("dewi")

	testing.SetHeight(100)

	// --- Lot 1: Arabika Kledung Natural 10kg, reserve 2 GNOT ---
	testing.SetRealm(testing.NewUserRealm(cheskopi))
	lot1 := lelangkopi.CreateLot(cross(cur), "Arabika Kledung Natural 10kg",
		"Temanggung, Jawa Tengah", "Kledung", 1400, "arabika", "natural",
		10000, 86, 2026, 2000000, 60, 10, 30, 30)
	println(ufmt.Sprintf("lot %d created", lot1))

	bidAs(cur, rina, lot1, 2000000)
	println("bid: rina 2000000 ugnot")
	bidAs(cur, agus, lot1, 2500000)
	println("bid: agus 2500000 ugnot")

	println(ufmt.Sprintf("min next bid: %d ugnot", lelangkopi.MinNextBid(cross(cur), lot1)))
	println(ufmt.Sprintf("claimable rina: %d ugnot", lelangkopi.ClaimableOf(cross(cur), rina)))

	testing.SetHeight(170)
	lelangkopi.CloseLot(cross(cur), lot1)
	println("lot 1 closed: winner agus, status awaiting_shipment, ship deadline 200")

	testing.SetHeight(175)
	testing.SetRealm(testing.NewUserRealm(cheskopi))
	lelangkopi.MarkShipped(cross(cur), lot1, "JNE REG 1234567890")
	println("lot 1 shipped: status awaiting_receipt, receipt deadline 205")

	testing.SetHeight(180)
	testing.SetRealm(testing.NewUserRealm(agus))
	lelangkopi.ConfirmReceipt(cross(cur), lot1)
	println("lot 1 confirmed: status settled")

	testing.SetRealm(testing.NewUserRealm(cheskopi))
	lelangkopi.ClaimAll(cross(cur))
	println(ufmt.Sprintf("seller claimed proceeds: %d ugnot", bal(cheskopi)))

	testing.SetRealm(testing.NewUserRealm(rina))
	lelangkopi.ClaimAll(cross(cur))
	println(ufmt.Sprintf("rina claimed outbid refund: %d ugnot", bal(rina)))

	// --- Lot 2: Robusta Wonokerso Washed 25kg, reserve 3 GNOT ---
	// Created at height 180, so EndHeight is 240; seller never ships
	// and the winner is refunded in full after the ship deadline (270).
	testing.SetRealm(testing.NewUserRealm(cheskopi))
	lot2 := lelangkopi.CreateLot(cross(cur), "Robusta Wonokerso Washed 25kg",
		"Temanggung, Jawa Tengah", "Wonokerso", 1350, "robusta", "washed",
		25000, 84, 2026, 3000000, 60, 10, 30, 30)
	println(ufmt.Sprintf("lot %d created", lot2))

	bidAs(cur, dewi, lot2, 3000000)
	println("bid: dewi 3000000 ugnot")

	testing.SetHeight(240)
	lelangkopi.CloseLot(cross(cur), lot2)
	println("lot 2 closed: status awaiting_shipment")

	testing.SetHeight(271)
	testing.SetRealm(testing.NewUserRealm(dewi))
	lelangkopi.ClaimRefund(cross(cur), lot2)
	println("lot 2 refunded: status refunded")

	lelangkopi.ClaimAll(cross(cur))
	println(ufmt.Sprintf("dewi claimed refund: %d ugnot", bal(dewi)))

	println(ufmt.Sprintf("realm balance: %d ugnot", bal(realmAddr)))
	println(lelangkopi.ListLots(cross(cur)))
}

// bidAs places a bid as the given bidder. testing.SetOriginSend does NOT
// credit the realm's bank balance, so the bid amount is minted to the
// realm to simulate the -send landing there (same pattern as the unit
// tests). SetRealm + call happen in this one frame (see the FRAME RULE
// in lelangkopi_test.gno).
func bidAs(cur realm, bidder address, lotID int64, amount int64) {
	testing.SetRealm(testing.NewUserRealm(bidder))
	testing.SetOriginSend(chain.Coins{{Denom: "ugnot", Amount: amount}})
	testing.IssueCoins(realmAddr, chain.Coins{{Denom: "ugnot", Amount: amount}})
	lelangkopi.Bid(cross(cur), lotID)
}

// bal reads an address's ugnot balance.
func bal(a address) int64 {
	return banker.NewReadonlyBanker().GetCoin(a, "ugnot")
}

// Output:
// lot 1 created
// bid: rina 2000000 ugnot
// bid: agus 2500000 ugnot
// min next bid: 2625000 ugnot
// claimable rina: 2000000 ugnot
// lot 1 closed: winner agus, status awaiting_shipment, ship deadline 200
// lot 1 shipped: status awaiting_receipt, receipt deadline 205
// lot 1 confirmed: status settled
// seller claimed proceeds: 2500000 ugnot
// rina claimed outbid refund: 2000000 ugnot
// lot 2 created
// bid: dewi 3000000 ugnot
// lot 2 closed: status awaiting_shipment
// lot 2 refunded: status refunded
// dewi claimed refund: 3000000 ugnot
// realm balance: 0 ugnot
// Daftar lot (2):
// #1 Arabika Kledung Natural 10kg — settled — tawaran tertinggi 2500000 ugnot (2 bid) — berakhir blok 160
// #2 Robusta Wonokerso Washed 25kg — refunded — tawaran tertinggi 3000000 ugnot (1 bid) — berakhir blok 240
