#!/usr/bin/env python3
"""Summarizes a Time Profiler trace from ios/scripts/profile.sh.

  profile-summary.py build/profile/time.trace

Every hang Instruments found (Microhang 250-500 ms, Hang over 500 ms), each
with where the main thread spent it: the innermost frame of the app's own
code in each sample, then the innermost frame of all. Exits 1 if there is a
Hang, or the trace has no samples (a recording that failed must not pass). A
Microhang alone is reported, not failed: on the simulator, the first keyboard
or the first map can take that long.
"""
import collections
import subprocess
import sys
import xml.etree.ElementTree as ET

APP = "BestCardPicker"
HARNESS = "XCTElementQuery"   # XCTest evaluating an element query inside the app
ROOTS = ("$main()", "entry_point")   # under every main thread sample


def export(trace, schema):
    xpath = f'/trace-toc/run[@number="1"]/data/table[@schema="{schema}"]'
    result = subprocess.run(["xcrun", "xctrace", "export", "--input", trace, "--xpath", xpath], capture_output=True)
    root = ET.fromstring(result.stdout) if result.returncode == 0 and result.stdout.strip() else None
    if root is None or root.find("node") is None:
        sys.exit(f"no {schema} table in {trace}: {result.stderr.decode().strip()}")
    return root


SEEN = {}   # id -> element, for the export being read


def rows(root):
    """Each row as {column: element}, with id/ref repeats filled in."""
    seen = SEEN
    seen.clear()

    def resolve(el):
        if "ref" in el.attrib:
            return seen[el.attrib["ref"]]
        if "id" in el.attrib:
            seen[el.attrib["id"]] = el
        for child in el:
            resolve(child)
        return el

    node = root.find("node")
    columns = [c.findtext("mnemonic") for c in node.find("schema").findall("col")]
    for row in node.findall("row"):
        yield dict(zip(columns, (resolve(el) for el in row)))


def frames(stack):
    """Frame names, innermost first, each with whether it's the app's own code."""
    out = []
    for frame in stack.iter("frame"):
        frame = SEEN.get(frame.attrib.get("ref"), frame)
        binary = frame.find("binary")
        binary = SEEN.get(binary.attrib.get("ref"), binary) if binary is not None else None
        mine = binary is not None and binary.attrib.get("name", "").startswith(APP)   # Debug: BestCardPicker.debug.dylib
        out.append((frame.attrib.get("name", "?"), mine))
    return out


def time_summary(trace):
    samples = [(int(r["time"].text), frames(r["stack"]))
               for r in rows(export(trace, "time-profile"))
               if r["thread"].attrib.get("fmt", "").startswith("Main Thread")]
    # A recording that failed to start still saves a trace, with no samples.
    if not samples:
        sys.exit(f"no main thread samples in {trace}: the recording didn't run")
    seconds = (samples[-1][0] - samples[0][0]) / 1e9
    print(f"main thread: {len(samples)} samples over {seconds:.0f} s")
    hangs = [(int(r["start"].text), int(r["duration"].text), r["hang-type"].text)
             for r in rows(export(trace, "potential-hangs"))]
    if not hangs:
        print("hangs: none")
        return 0
    hard = 0
    for start, duration, kind in hangs:
        # Per sample: the innermost frame of the app's own code (below main),
        # and the innermost frame of all, where the time went.
        own, system = collections.Counter(), collections.Counter()
        during = [stack for t, stack in samples if start <= t <= start + duration]
        # The flow test finding elements: XCTest runs that query on the app's
        # main thread. No one using the app causes it, so it isn't counted.
        by_test = sum(any(HARNESS in name for name, _ in stack) for stack in during) >= 0.8 * len(during) > 0
        if kind != "Microhang" and not by_test:
            hard += 1
        for stack in during:
            own[next((name for name, mine in stack if mine and not name.endswith(ROOTS)), "(none: system only)")] += 1
            if stack:
                system[stack[0][0]] += 1
        note = " (XCTest's own element query, not counted)" if by_test else ""
        print(f"{kind}: {duration / 1e6:.0f} ms at {start / 1e9:.1f} s ({len(during)} main thread samples){note}")
        for name, n in own.most_common(8):
            print(f"    app  {n:4d}  {name[:150]}")
        for name, n in system.most_common(8):
            print(f"    sys  {n:4d}  {name[:150]}")
    print(f"hangs: {hard} counted Hang, {len(hangs)} in all")
    return 1 if hard else 0


if __name__ == "__main__":
    sys.exit(time_summary(sys.argv[1]))
