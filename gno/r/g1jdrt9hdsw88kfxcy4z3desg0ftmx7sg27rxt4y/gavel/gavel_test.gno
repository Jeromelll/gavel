package gavel

import (
	"strconv"
	"strings"
	"testing"
	"time"
)

// seedAuction inserts an auction directly, for the tests that only exercise
// rendering (the write path is covered by the filetests, which go through the
// real caller checks).
func seedAuction(title, desc string, reserve, commitEnd, revealEnd int64) uint64 {
	lastID++
	a := &Auction{
		ID:          lastID,
		Seller:      address("g1jdrt9hdsw88kfxcy4z3desg0ftmx7sg27rxt4y"),
		Title:       title,
		Description: desc,
		Reserve:     reserve,
		CommitEnd:   commitEnd,
		RevealEnd:   revealEnd,
		CreatedAt:   time.Now().Unix(),
	}
	auctions = append(auctions, a)
	byID[a.ID] = a
	return a.ID
}

// TestCommitHash pins the commitment preimage. The web client computes the same
// string with WebCrypto; if this vector changes, every commitment already on
// chain stops opening, so treat a change as breaking.
func TestCommitHash(t *testing.T) {
	got := CommitHash(1, address("g1jdrt9hdsw88kfxcy4z3desg0ftmx7sg27rxt4y"), 5000000, "pepper")
	want := "228742ad0ef4082aa66e7fee58450710c7a623fd542e992425acdec7f0cc576f"
	if got != want {
		t.Fatalf("commit hash mismatch: got %s want %s", got, want)
	}
}

func TestGnotFormatting(t *testing.T) {
	cases := []struct {
		in   int64
		want string
	}{
		{0, "0 GNOT"},
		{1_000_000, "1 GNOT"},
		{1_500_000, "1.5 GNOT"},
		{2_000_100, "2.0001 GNOT"},
		{700_000, "0.7 GNOT"},
	}
	for _, c := range cases {
		if got := gnot(c.in); got != c.want {
			t.Fatalf("gnot(%d) = %q want %q", c.in, got, c.want)
		}
	}
}

func TestDurationFormatting(t *testing.T) {
	cases := []struct {
		in   int64
		want string
	}{
		{0, "0s"},
		{-5, "0s"},
		{42, "42s"},
		{90, "1m 30s"},
		{3720, "1h 2m"},
		{90000, "1d 1h"},
	}
	for _, c := range cases {
		if got := duration(c.in); got != c.want {
			t.Fatalf("duration(%d) = %q want %q", c.in, got, c.want)
		}
	}
}

// TestRenderEscapesUserText is the one that matters for the public page: a title
// must not be able to close its own table cell or open a heading.
func TestRenderEscapesUserText(t *testing.T) {
	now := time.Now().Unix()
	auctions = nil
	byID = map[uint64]*Auction{}
	lastID = 0

	hostile := "| x |\n# owned\n[click](https://evil.example)"
	id := seedAuction(hostile, hostile, 1_000_000, now+600, now+1200)
	page := Render("auction/" + strconv.FormatUint(id, 10))
	if strings.Contains(page, "\n# owned\n") {
		t.Fatalf("a heading in user text escaped its block:\n%s", page)
	}
	if strings.Contains(page, "](https://evil.example)") {
		t.Fatalf("a link in user text escaped its block:\n%s", page)
	}
	if !strings.Contains(page, "owned") {
		t.Fatalf("the title should still be readable")
	}
}

func TestRenderIndexAndJSONSmoke(t *testing.T) {
	now := time.Now().Unix()
	auctions = nil
	byID = map[uint64]*Auction{}
	lastID = 0

	seedAuction("Tankard", "dented", 2_000_000, now+600, now+1200)

	if page := Render(""); !strings.Contains(page, "Tankard") {
		t.Fatalf("index page does not list the auction:\n%s", page)
	}
	j := Render("json")
	for _, want := range []string{`"auctions":[`, `"title":"Tankard"`, `"reserve":2000000`, `"phase":"committing"`} {
		if !strings.Contains(j, want) {
			t.Fatalf("json missing %s: %s", want, j)
		}
	}
	if Render("nope") == "" {
		t.Fatalf("unknown paths must still render something")
	}
}
