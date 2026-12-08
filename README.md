# Gavel

**Sealed-bid auctions on Gno.land. The winner pays the second-highest bid.**

Live realm (Onyx testnet): https://gnoweb.onyx.testnets.gno.land/r/g1jdrt9hdsw88kfxcy4z3desg0ftmx7sg27rxt4y/gavel/v2
Web client: https://jeromelll.github.io/gavel/
Demo video: [docs/demo.mp4](docs/demo.mp4) — one real auction, start to finish, on onyx-1

Three bidders ran through that realm in front of the camera. `dave` committed
4 GNOT and won, paying **2 GNOT** — the second-highest revealed bid, which was also
the reserve. `carol` committed but never revealed, so her bond went to the seller,
and `alice` was refunded in full. That is auction `#7`; the realm's balance after
settlement is zero.

---

## The problem

On a public chain everything is public. An open ascending auction therefore
isn't a market, it's a race: whoever bids last, knowing everyone else's maximum,
wins and pays one increment above it. The seller gets close to the second-highest
valuation no matter what the highest bidder actually thought the thing was worth,
and the highest bidder's private information is published to every competitor the
moment they act.

You cannot fix that by hiding the mempool. You fix it by making the bid itself a
commitment, and by changing what the winner pays.

## How it works

Three phases, all driven by the chain clock.

**1. Commit.** A bidder sends one hash and a fixed bond:

```
commitment = sha256("<auction id>|<bidder address>|<amount in ugnot>|<salt>")
CommitBid(id, commitment)      // must send exactly 1 GNOT
```

Nothing about the bid is recoverable from the commitment, and — this is the part
that is easy to get wrong — **the bond is the same for every bidder**. A bond
sized to the bid (say 10% of it) would publish the bid it is supposed to hide, so
the deposit is flat and the seal survives.

**2. Reveal.** Commitments close, then bidders publish the amount and salt and
escrow the amount in the same call:

```
RevealBid(id, amount, salt)    // must send exactly `amount`
```

The realm rebuilds `sha256(id|bidder|amount|salt)` and compares it to the stored
commitment byte for byte. A commitment that does not open to its own hash is not
a bid. The bid only becomes public after the commit window has closed, when it
can no longer be used against anyone.

**3. Settle.** Anyone can call it once the reveal window closes:

```
Settle(id)
```

The highest revealed bid that clears the reserve wins, and pays **the
second-highest qualifying bid** (or the reserve, if only one bid qualifies). That
second-price rule is what makes bidding your true value safe: you never pay more
than you said you would, and shading your bid only loses auctions you would have
won. Paying the second price is also what a sealed-bid market converges to when
bidders are uncertain about each other — the first-price rule pushes everyone to
guess and shade, and the guesses drift.

### The money, exactly

- The realm holds exactly what it owes: bonds + revealed amounts.
- A loser is refunded its amount **and** its bond.
- The winner is refunded `amount - price`, plus its bond.
- A commitment that is never revealed forfeits its bond to the seller. Without
  that, a bidder could open a commitment only once winning was already certain,
  which would deny the seller the second price entirely.
- After settlement the realm's balance is **zero**. Nothing is stranded, and the
  settlement transaction proves it.

All arithmetic is integer ugnot. No floats, no rounding, no dust.

### The seller cannot bid

A bidder who is also the seller can push the second price up at no risk. The
realm refuses `CommitBid` from the auction's seller address.

## What is on chain

Everything that matters: auctions, commitments, revealed amounts, the outcome,
and the coins. The realm has no owner, no admin key, no pause switch and no
upgrade path — the only way to change its behaviour is to deploy a new realm.

`Render` is the app. gnoweb executes it against live state, so the auction house
is readable with no frontend, no indexer and no server:

- `/` — the auction list
- `:auction/<id>` — one auction: phase, deadlines, sealed commitments, revealed
  bids, result, and the exact hash rule used to verify each reveal
- `:json` — the same state as JSON, which is what the web client reads

The web client ([`index.html`](index.html)) is a single file with no build step
and no backend. It talks to the chain over JSON-RPC (`abci_query` →
`vm/qrender`), computes commitments in the browser with WebCrypto, and — the
point of the whole exercise — lets a bidder **re-derive their own commitment and
compare it with the one on chain** before revealing, so the seal is verified by
the person it protects rather than trusted.

## Repo layout

```
gno/
  gnowork.toml
  r/g1jdrt9…/gavel/          the realm: gavel.gno, render.gno
    gavel_test.gno           unit tests (hash vector, formatting, render escaping)
  r/jeromell/gavelflow/
    filetests/z_1_flow_filetest.gno   a real three-bidder run against the realm
index.html                   web client (published by GitHub Pages)
deploy/gavel/                exactly the files that were deployed
scripts/demo_record.py       drives one real auction on onyx-1 and records the client
docs/demo.mp4                the recording it produced
docs/shots/                  stills from the live site (list.png, settled-auction.png)
```

## Run the tests

```sh
cd gno
gno test ./...
```

The filetest is the interesting one: three bidders commit 3, 5 and 4 GNOT, reveal,
and settle. It asserts the winner (5 GNOT) pays **4 GNOT**, that each loser is
refunded in full, that the seller receives exactly the price, and that the realm
holds zero afterwards.

```
auction id: 1
bonds escrowed: 3000000
escrow after reveals: 15000000
price paid (second-highest bid): 4000000
winner keeps bid-minus-price plus bond: 2000000
loser refunded in full: 4000000
other loser refunded in full: 5000000
seller received the price: 4000000
realm holds nothing: 0
```

## Deploy it yourself

```sh
# a key with testnet GNOT from https://faucet.gno.land
gnokey maketx addpkg mykey \
  -pkgpath gno.land/r/<your-address>/gavel \
  -pkgdir ./deploy/gavel \
  -gas-fee 8000000ugnot -gas-wanted 40000000 \
  -broadcast -chainid onyx-1 -remote https://rpc.onyx.testnets.gno.land:443
```

Change `PkgPath` in `gavel.gno` first: it is only used for the copy-paste
commands printed on the rendered page.

## Contract surface

| function | who | sends |
|---|---|---|
| `CreateAuction(cur, title, desc, reserve, commitEnd, revealEnd) uint64` | anyone | — |
| `CommitBid(cur, id, commitment)` | any bidder except the seller | exactly `Bond` (1 GNOT) |
| `RevealBid(cur, id, amount, salt)` | the bidder who committed | exactly `amount` |
| `Settle(cur, id)` | anyone, after `revealEnd` | — |
| `Render(path) string` | read-only | — |
| `CommitHash(id, bidder, amount, salt) string` | read-only helper | — |

Limits that exist to bound gas, not to shape the product: 64 commitments per
auction, windows between 60 seconds and 30 days, 96-byte titles.

Events: `AuctionCreated`, `BidCommitted`, `BidRevealed`, `AuctionSettled`.

## What this does not solve

Worth being explicit, because the interesting part of a sealed-bid design is
where it breaks:

- **Reveal-phase information.** A bidder who reveals early publishes their
  maximum while others can still choose whether to reveal. The second-price rule
  makes telling the truth weakly dominant, so this mostly costs the seller the
  second price rather than letting someone win cheaply — and the forfeited bond
  is what makes skipping the reveal expensive. It is a mitigation, not an
  impossibility result.
- **Seller reputation.** Nothing stops a seller from relisting forever or
  shipping nothing. That is a reputation problem, not an auction one, and this
  realm deliberately does not pretend to solve it.
- **Denial by bond.** A bidder can fill slots with commitments and never reveal,
  paying 1 GNOT each. The cap of 64 bounds the damage; the forfeit prices it.
- **No sealed-bid privacy against the chain itself.** The amount is escrowed at
  reveal, so it is public from then on — by design. Between commit and reveal,
  the only thing on chain is a hash.

## Tests, honestly

`gno test ./...` runs the unit tests and the filetest described above. They cover
the second-price outcome, refunds in both the sold and unsold case, the bond
forfeit, a wrong-salt reveal, the seller-bid refusal, both window edges, a double
commit, a short bond, a double settle, an early settle, a bid exactly at the
reserve, the tie-break, and render escaping against a hostile title.
