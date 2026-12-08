#!/usr/bin/env python3
"""Drive one real auction on the Onyx testnet and record the web client.

Everything this script does is a real transaction on onyx-1: three commitments,
three reveals, one settlement. The recording is the client reading that chain.
"""
import hashlib
import json
import os
import subprocess
import sys
import time

from playwright.sync_api import sync_playwright

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GNO_HOME = os.path.join(ROOT, ".gno-home")
PKG = "gno.land/r/g1jdrt9hdsw88kfxcy4z3desg0ftmx7sg27rxt4y/gavel/v2"
RPC = "https://rpc.onyx.testnets.gno.land:443"
SITE = "https://jeromelll.github.io/gavel/"

with open(os.path.join(ROOT, "scripts", ".keys.json")) as _f:
    _k = json.load(_f)
KEYS = {k: (v["pw"], v["addr"]) for k, v in _k.items()}
BOND = 1_000_000


def gnokey(key, *args, send=None):
    pw = KEYS[key][0]
    cmd = ["gnokey", "maketx", *args, "--gas-fee", "1000000ugnot",
           "--gas-wanted", "20000000", "--broadcast",
           "--chainid", "onyx-1", "--remote", RPC, "-home", GNO_HOME,
           "-insecure-password-stdin", key]
    if send:
        cmd[2:2] = ["send", "--to", send[1], "--send", send[0]]
        cmd = [c for c in cmd if c not in ("send",)]
        cmd = ["gnokey", "maketx", "send", "--to", send[1], "--send", send[0],
               "--gas-fee", "1000000ugnot", "--gas-wanted", "20000000",
               "--broadcast", "--chainid", "onyx-1", "--remote", RPC,
               "-home", GNO_HOME, "-insecure-password-stdin", key]
    out = subprocess.run(cmd, input=pw + "\n", capture_output=True, text=True)
    ok = "OK!" in (out.stdout + out.stderr)
    if not ok:
        print(out.stdout[-500:], out.stderr[-500:], file=sys.stderr)
    return ok, out.stdout + out.stderr


def call(key, fn, *args, send_ugnot=None):
    cmd = ["gnokey", "maketx", "call", "-pkgpath", PKG, "-func", fn]
    for a in args:
        cmd += ["-args", str(a)]
    cmd += ["--gas-fee", "1000000ugnot", "--gas-wanted", "20000000", "--broadcast",
            "--chainid", "onyx-1", "--remote", RPC, "-home", GNO_HOME,
            "-insecure-password-stdin", key]
    if send_ugnot:
        cmd += ["-send", f"{send_ugnot}ugnot"]
    out = subprocess.run(cmd, input=KEYS[key][0] + "\n", capture_output=True, text=True)
    blob = out.stdout + out.stderr
    print(("  ok  " if "OK!" in blob else "  ERR ") + fn + " " + " ".join(map(str, args))[:80])
    if "OK!" not in blob:
        print(blob[-400:], file=sys.stderr)
    return "OK!" in blob


def call_retry(key, fn, *args, send_ugnot=None, tries=2):
    """The public RPC drops requests in bursts; a dropped tx just needs resending."""
    for i in range(tries):
        if call(key, fn, *args, send_ugnot=send_ugnot):
            return True
        time.sleep(2 + i)
    return False


def commit_hash(aid, addr, amount, salt):
    pre = f"{aid}|{addr}|{amount}|{salt}"
    return hashlib.sha256(pre.encode()).hexdigest()


def main():
    outdir = os.path.join(ROOT, "video")
    os.makedirs(outdir, exist_ok=True)

    now = int(time.time())
    commit_end = now + 75
    reveal_end = commit_end + 80

    print("creating auction…")
    ok = call_retry("tavern", "CreateAuction", "Lot 2 · the tavern's brass key",
                    "Cut at the tavern door in 1998. The lock is long gone; the key is not.",
                    2_000_000, commit_end, reveal_end)
    if not ok:
        sys.exit("could not create the auction")
    aid = None
    # read the id back from the chain
    q = subprocess.run(["gnokey", "query", "-remote", RPC, "vm/qrender",
                        "-data", f"{PKG}:json"], capture_output=True, text=True)
    body = q.stdout.split("data: ", 1)[-1].strip().strip('"')
    try:
        aid = int(json.loads(body.encode().decode("unicode_escape").strip('"'))["auctions"][-1]["id"])
    except Exception:
        raw = body.encode().decode("unicode_escape")
        aid = int(raw.split('"id":')[-1].split(",")[0])
    print("auction id", aid)

    bids = [("alice", 2_000_000, "a1"), ("dave", 4_000_000, "d1"), ("carol", 3_000_000, "c1")]

    with sync_playwright() as p:
        browser = p.chromium.launch(channel="chrome")
        ctx = browser.new_context(viewport={"width": 1280, "height": 800},
                                  record_video_dir=outdir,
                                  record_video_size={"width": 1280, "height": 800})
        page = ctx.new_page()
        page.goto(SITE, wait_until="networkidle")
        page.wait_for_timeout(2500)
        # open the new auction the way a visitor would
        for sel in (f'a[href="#/auction/{aid}"]', f"text=Lot 3"):
            el = page.query_selector(sel)
            if el:
                el.click()
                break
        page.wait_for_timeout(2500)

        def refresh(pause=2500):
            btn = page.query_selector("#refresh")
            if btn:
                btn.click()
            else:
                page.reload(wait_until="networkidle")
            page.wait_for_timeout(pause)

        print("commits…")
        for key, amount, salt in bids:
            addr = KEYS[key][1]
            call_retry(key, "CommitBid", aid, commit_hash(aid, addr, amount, salt), send_ugnot=BOND)
            refresh(2000)

        # wait out the commit window, refreshing so the phase change is visible
        while time.time() < commit_end + 3:
            page.wait_for_timeout(4000)
            refresh(1200)

        print("reveals…")
        for key, amount, salt in bids:
            call_retry(key, "RevealBid", aid, amount, salt, send_ugnot=amount)
            refresh(2000)

        while time.time() < reveal_end + 3:
            page.wait_for_timeout(4000)
            refresh(1200)

        print("settling…")
        call_retry("alice", "Settle", aid)
        refresh(3000)
        page.wait_for_timeout(4000)

        video = page.video.path()
        ctx.close()
        browser.close()

    print("video:", video)
    with open(os.path.join(outdir, "last-run.json"), "w") as f:
        json.dump({"auction": aid, "video": video, "commit_end": commit_end,
                   "reveal_end": reveal_end, "bids": bids}, f, indent=1)


if __name__ == "__main__":
    main()
