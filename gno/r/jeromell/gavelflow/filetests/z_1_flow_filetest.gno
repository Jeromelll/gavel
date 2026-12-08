// PKGPATH: gno.land/r/jeromell/main

package main

import (
	"chain"
	"chain/banker"
	"strconv"
	"testing"
	"time"

	"gno.land/r/g1jdrt9hdsw88kfxcy4z3desg0ftmx7sg27rxt4y/gavel"
)

var (
	mainAddr  = chain.PackageAddress("gno.land/r/jeromell/main")
	gavelAddr = chain.PackageAddress("gno.land/r/g1jdrt9hdsw88kfxcy4z3desg0ftmx7sg27rxt4y/gavel")

	seller = address("g1jdrt9hdsw88kfxcy4z3desg0ftmx7sg27rxt4y")
	alice  = address("g1dmt3sa5ucvecxuhf3j6ne5r0e3z4x7h6c03xc0")
	bob    = address("g1akeqsvhucjt8gf5yupyzjxsjd29wv8fayng37c")
	carol  = address("g1m7z09peykm6tlj8y6947ehzdyjsxf92gjan93m")
	dave   = address("g1jg8mtutu9khhfwc4nxmuhcpftf0pajdhfvsqf5")
)

// move really moves coins from the test package to the realm, then fakes the
// message envelope the realm validates against.
func move(cur realm, amount int64) {
	// cur is live-bound to the current realm, so put this test package back in
	// the frame before minting a banker for it.
	testing.SetRealm(testing.NewCodeRealm("gno.land/r/jeromell/main"))
	coins := chain.Coins{chain.NewCoin("ugnot", amount)}
	testing.IssueCoins(mainAddr, coins)
	b := banker.NewBanker(banker.BankerTypeRealmSend, cur)
	b.SendCoins(mainAddr, gavelAddr, coins)
	testing.SetOriginSend(coins)
}

func bal(a address) int64 {
	return banker.NewReadonlyBanker().GetCoin(a, "ugnot")
}

func advance(sec int64) {
	ctx := testing.GetContext()
	ctx.Time = ctx.Time.Add(time.Duration(sec) * time.Second)
	ctx.Height = ctx.Height + sec/5
	testing.SetContext(ctx)
}

func expect(name string, got, want int64) {
	if got != want {
		panic(name + ": got " + strconv.FormatInt(got, 10) + " want " + strconv.FormatInt(want, 10))
	}
	println(name+":", got)
}

func main(cur realm) {
	now := time.Now().Unix()

	// ---- the seller opens an auction: 2 GNOT reserve, 120s to commit, 300s to reveal
	testing.SetRealm(testing.NewUserRealm(seller))
	id := gavel.CreateAuction(cross(cur), "A brass tankard", "one dent, still holds beer",
		2_000_000, now+120, now+300)
	if id != 1 {
		panic("expected auction id 1")
	}
	println("auction id:", id)

	// ---- three sealed commitments: 3, 5 and 4 GNOT, each with the 1 GNOT bond
	move(cur, gavel.Bond)
	testing.SetRealm(testing.NewUserRealm(alice))
	gavel.CommitBid(cross(cur), id, gavel.CommitHash(id, alice, 3_000_000, "a"))

	move(cur, gavel.Bond)
	testing.SetRealm(testing.NewUserRealm(bob))
	gavel.CommitBid(cross(cur), id, gavel.CommitHash(id, bob, 5_000_000, "b"))

	move(cur, gavel.Bond)
	testing.SetRealm(testing.NewUserRealm(carol))
	gavel.CommitBid(cross(cur), id, gavel.CommitHash(id, carol, 4_000_000, "c"))

	expect("bonds escrowed", bal(gavelAddr), 3*gavel.Bond)

	// ---- the commit window closes; the bids open, escrowing the bid itself
	advance(130)

	move(cur, 3_000_000)
	testing.SetRealm(testing.NewUserRealm(alice))
	gavel.RevealBid(cross(cur), id, 3_000_000, "a")

	move(cur, 5_000_000)
	testing.SetRealm(testing.NewUserRealm(bob))
	gavel.RevealBid(cross(cur), id, 5_000_000, "b")

	move(cur, 4_000_000)
	testing.SetRealm(testing.NewUserRealm(carol))
	gavel.RevealBid(cross(cur), id, 4_000_000, "c")

	expect("escrow after reveals", bal(gavelAddr), 3*gavel.Bond+12_000_000)

	// ---- anyone settles, once the reveal window has closed
	advance(200)
	testing.SetRealm(testing.NewUserRealm(dave))
	gavel.Settle(cross(cur), id)

	a := gavel.GetAuction(id)
	if !a.Settled || !a.Sold {
		panic("expected a settled sale")
	}
	if a.Winner != bob {
		panic("expected bob (5 GNOT) to win, got " + a.Winner.String())
	}
	// The winner pays the second-highest bid, not its own.
	expect("price paid (second-highest bid)", a.Price, 4_000_000)

	expect("winner keeps bid-minus-price plus bond", bal(bob), 1_000_000+gavel.Bond)
	expect("loser refunded in full", bal(alice), 3_000_000+gavel.Bond)
	expect("other loser refunded in full", bal(carol), 4_000_000+gavel.Bond)
	expect("seller received the price", bal(seller), 4_000_000)
	expect("realm holds nothing", bal(gavelAddr), 0)
}

// Output:
// auction id: 1
// bonds escrowed: 3000000
// escrow after reveals: 15000000
// price paid (second-highest bid): 4000000
// winner keeps bid-minus-price plus bond: 2000000
// loser refunded in full: 4000000
// other loser refunded in full: 5000000
// seller received the price: 4000000
// realm holds nothing: 0
