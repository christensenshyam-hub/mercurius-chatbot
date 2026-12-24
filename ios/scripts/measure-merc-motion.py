#!/usr/bin/env python3
"""Does Merc's motion slow the chat down? Times the same sends with it on and off.

A DEBUG build in the simulator asks the same question again and again by itself
(-MeasureSends) and logs how long each first word and each card took to reach
the page (ChatTurnTiming, category turnTiming: numbers only). Runs alternate on,
off, on, off, so two "on" runs show how much a run differs from itself.

Needs a mock relay on localhost:3000 (ANTHROPIC_MOCK=1), never a real one, with
SESSION_PER_MIN=100 (the default 10 stops the eleventh send):
    ios/scripts/measure-merc-motion.py --sim <udid> --app <Mercurius.app> [--sends 20] [--rounds 2]
"""
import argparse, json, re, statistics as st, subprocess, sys, time
from datetime import datetime

BUNDLE = "com.mayoailiteracy.mercurius.native"
SUBSYSTEM = "com.mayoailiteracy.mercurius"
# Received: the chat has it. The other two: SwiftUI has put it on the page.
KINDS = ("token_received_ms", "card_received_ms", "first_token_ms", "card_ms")


def sh(*cmd):
    return subprocess.run(cmd, capture_output=True, text=True)


def measure(a, motion_on):
    # The first send warms everything up and is dropped.
    count = a.sends + 1
    start = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    sh("xcrun", "simctl", "terminate", a.sim, BUNDLE)
    r = sh("xcrun", "simctl", "launch", a.sim, BUNDLE, "-UITests", "YES", "-UseLocalServer", "YES",
           "-hasSeenOnboarding", "YES", "-consentVersion", "1", "-hasSeenChatInputHint", "YES",
           "-seenAllModeDescriptions", "YES", "-EphemeralSession", "YES", "-Coach", "YES",
           "-MercMotionOff", "NO" if motion_on else "YES", "-MeasureSends", str(count))
    if r.returncode:
        sys.exit(r.stderr)
    deadline = time.time() + count * 12 + 30
    while True:
        time.sleep(5)
        out = sh("xcrun", "simctl", "spawn", a.sim, "log", "show", "--start", start, "--style", "ndjson",
                 "--predicate", f'subsystem == "{SUBSYSTEM}" AND category == "turnTiming"').stdout
        lines = [json.loads(l).get("eventMessage", "") for l in out.splitlines() if l.startswith("{")]
        if any(l.startswith("done=") for l in lines):
            break
        if time.time() > deadline:
            sys.exit(f"the app never finished: {len(lines)} lines")
    sh("xcrun", "simctl", "terminate", a.sim, BUNDLE)
    found = {k: [int(m[1]) for l in lines if (m := re.match(rf"{k}=(\d+)", l))] for k in KINDS}
    for k, v in found.items():
        if len(v) != count:
            sys.exit(f"{k}: {len(v)} of {count} sends were timed")
    return {k: v[1:] for k, v in found.items()}


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--sim", required=True)
    p.add_argument("--app", required=True)
    p.add_argument("--sends", type=int, default=20)
    p.add_argument("--rounds", type=int, default=2)
    a = p.parse_args()
    if sh("xcrun", "simctl", "install", a.sim, a.app).returncode:
        sys.exit("install failed")
    runs = {True: [], False: []}
    for i in range(a.rounds):
        # Which goes first alternates, so a drift doesn't favour one.
        for on in ((True, False) if i % 2 == 0 else (False, True)):
            runs[on].append(measure(a, on))
    for k in KINDS:
        print(f"\n{k}")
        for on in (True, False):
            for i, r in enumerate(runs[on], 1):
                v = r[k]
                print(f"  {'on ' if on else 'off'} run {i}: n={len(v)} mean={st.mean(v):.1f} sd={st.stdev(v):.1f} "
                      f"median={st.median(v):.1f} min={min(v)} max={max(v)}")
        on, off = ([x for r in runs[m] for x in r[k]] for m in (True, False))
        diff = st.mean(on) - st.mean(off)
        error = (st.variance(on) / len(on) + st.variance(off) / len(off)) ** 0.5
        spread = {m: max(st.mean(r[k]) for r in runs[m]) - min(st.mean(r[k]) for r in runs[m]) for m in runs}
        print(f"  on - off = {diff:+.1f} ms (standard error {error:.1f}); "
              f"on runs differ by {spread[True]:.1f}, off runs by {spread[False]:.1f}")
        print(f"  smaller than the difference between two 'on' runs: {'yes' if abs(diff) < spread[True] else 'no'}; "
              f"within two standard errors: {'yes' if abs(diff) < 2 * error else 'no'}")


main()
