# DoraHacks submission — Gnome Tavern Hackathon

**Project name:** Gavel
**One-liner:** Sealed-bid auctions on Gno.land — the winner pays the second-highest bid.

- **Live realm (Onyx testnet):** https://gnoweb.onyx.testnets.gno.land/r/g1jdrt9hdsw88kfxcy4z3desg0ftmx7sg27rxt4y/gavel/v2
- **Repository:** https://github.com/Jeromelll/gavel
- **Web client:** https://jeromelll.github.io/gavel/
- **Demo video:** `docs/demo.mp4` (also linked from the repo README)

## Short description

A public chain has no secrets: every transaction, and every coin amount, is
visible before an auction closes. An open ascending auction there is a race —
whoever bids last, knowing everyone else's maximum, wins. Gavel removes the race
instead of trying to win it.

Bidders commit only a hash and a **fixed** bond (a bond sized to the bid would
publish the bid). After the commit window closes, they reveal the amount and salt
and escrow the amount in the same call; the realm rebuilds
`sha256(id|bidder|amount|salt)` and compares it byte for byte. The highest
revealed bid wins and pays the **second-highest** qualifying bid, so bidding your
true value is safe: you never pay more than you said, and shading only loses
auctions you would have won. Unrevealed commitments forfeit their bond to the
seller — that is what stops someone from opening a commitment only once winning
is already certain.

The realm holds exactly what it owes and holds **zero** after settlement. No
owner, no admin key, no pause, no upgrade path. `Render` is the entire app: the
auction house is readable in gnoweb with no frontend, no indexer and no server,
which is also where the transactions and the money can be verified.

## What the judges can do in 60 seconds

1. Open the realm link. The list page is live chain state.
2. Open an auction: deadlines, the sealed commitments (hash prefixes only), the
   revealed bids, and — after settlement — the price and the winner.
3. Open `:json` on any auction to see the same state as structured data (that is
   what the web client reads).
4. Or clone the repo and run `cd gno && gno test ./...` — the filetest drives a
   real three-bidder auction (3, 5 and 4 GNOT), asserts the 5 GNOT bidder pays
   4 GNOT, that losers are refunded in full, and that the realm ends at zero.
   Auction `#7` on Onyx is the same flow run live for the demo video: a 4 GNOT bid
   won and paid 2, and an unrevealed commitment forfeited its bond to the seller.

## Technical notes

- Written against Gno v1.8.1 (the version Onyx runs today): `chain/banker`,
  explicit `cur realm` parameters, `cur.Previous().IsUserCall()` guards on every
  value-moving entry point, `chain.Emit` events.
- Integer-only arithmetic in ugnot; no floats, no rounding, no dust.
- User-supplied text is escaped with `chain/markdown` before it reaches `Render`,
  so a hostile title cannot break out of its table cell or open a heading (there
  is a test for exactly that).
- 64 commitments per auction and 60s–30d windows bound settlement gas.

## Known limits (deliberate)

Reveal-phase information, seller reputation, and bond-denial griefing are
discussed in the README's "What this does not solve" — the second-price rule plus
the bond forfeit mitigate the first and third; the second is a reputation problem
this realm does not pretend to solve.
