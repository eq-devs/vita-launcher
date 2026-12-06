#!/usr/bin/env python3
"""Summarise an Animation Hitches .trace (xctrace): the app's hitches, and the render server's
and GPU's time per frame, in the second after each step of a marks file (lines "<epoch> <step>"),
else for the whole trace. Usage: hitch-summary.py <trace> [marks]"""
import datetime, re, subprocess, sys, xml.etree.ElementTree as ET


def table(schema):
    xml = subprocess.run(["xcrun", "xctrace", "export", "--input", sys.argv[1], "--xpath",
                          f'/trace-toc/run[@number="1"]/data/table[@schema="{schema}"]'],
                         capture_output=True, check=True).stdout
    ids, rows = {}, []
    for row in ET.fromstring(xml).iter("row"):
        vals = []
        for el in row:
            if "ref" in el.attrib: el = ids[el.attrib["ref"]]
            elif "id" in el.attrib: ids[el.attrib["id"]] = el
            vals.append(el)
        rows.append(vals)
    return rows


# (start s, duration ms) of the app's hitches; render and GPU time of every frame (ms), and
# the render's offscreen passes.
hitches = [(int(v[0].text) / 1e9, int(v[1].text) / 1e6) for v in table("hitches") if v[3].text == "0"]
renders = [(int(v[0].text) / 1e9, int(v[1].text) / 1e6, int(v[3].text)) for v in table("hitches-renders")]
gpu = [(int(v[0].text) / 1e9, int(v[1].text) / 1e6) for v in table("hitches-gpu")]


def pct(xs, p):
    xs = sorted(xs)
    return xs[min(len(xs) - 1, int(p * len(xs)))] if xs else 0.0


def line(name, a, b):
    h = [d for s, d in hitches if a <= s < b]
    r = [d for s, d, _ in renders if a <= s < b]
    off = max([o for s, _, o in renders if a <= s < b], default=0)
    g = [d for s, d in gpu if a <= s < b]
    print(f"HITCHES {name}: {len(h)} · {sum(h):.0f} ms · worst {max(h, default=0):.1f} ms"
          f" | render p50 {pct(r, .5):.2f} max {max(r, default=0):.2f} ms, offscreen passes ≤{off}"
          f" | gpu p50 {pct(g, .5):.2f} max {max(g, default=0):.2f} ms")


if len(sys.argv) > 2:
    toc = subprocess.run(["xcrun", "xctrace", "export", "--input", sys.argv[1], "--toc"],
                         capture_output=True, check=True).stdout.decode()
    t0 = datetime.datetime.fromisoformat(re.search(r"<start-date>([^<]+)</start-date>", toc).group(1)).timestamp()
    for l in open(sys.argv[2]):
        t, name = l.split(" ", 1)
        a = float(t) - t0
        line(name.strip(), a, a + 1.0)
else:
    line("whole trace", 0, 1e9)
