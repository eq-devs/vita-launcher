#!/usr/bin/env python3
"""Compares two headless runs (scripts/headless-check.sh) frame by frame and motion by motion.

Frames: every PNG/JPEG must be byte-identical (the headless run is deterministic: virtual
clock, seeded phases). Motion: every Core Animation animation must have the same parameters;
start times of repeating animations are compared as offsets from the first one in the same
step (they depend on wall time otherwise).
Usage: scripts/compare-frames.py <before-dir> <after-dir>
"""
import json, os, sys

a, b = sys.argv[1], sys.argv[2]
files = sorted(os.path.relpath(os.path.join(r, f), a) for r, _, fs in os.walk(a) for f in fs
               if f.endswith((".png", ".jpg")))
diff = [f for f in files if not os.path.exists(os.path.join(b, f))
        or open(os.path.join(a, f), "rb").read() != open(os.path.join(b, f), "rb").read()]
print(f"frames: {len(files) - len(diff)} of {len(files)} identical")
for f in diff[:20]:
    print("  differs:", f)

ma = json.load(open(os.path.join(a, "motion.json")))
mb = json.load(open(os.path.join(b, "motion.json")))
problems = []
for step in sorted(set(ma) | set(mb)):
    sa, sb = ma.get(step, {}), mb.get(step, {})
    for k in sorted(set(sa) | set(sb)):
        if k not in sa or k not in sb:
            problems.append(f"{step}: {k} only in {'before' if k in sa else 'after'}")
            continue
        x, y = dict(sa[k]), dict(sb[k])
        bx, by = x.pop("begin"), y.pop("begin")
        if x != y:
            problems.append(f"{step}: {k} {sorted(set(x.items()) ^ set(y.items()))}")
        if x.get("repeat") != "inf" and abs(float(bx) - float(by)) > 0.05:
            problems.append(f"{step}: {k} begin {bx} vs {by}")
    # Phase offsets of the repeating animations, relative to the first one.
    def offsets(s):
        out = {}
        for name in {k.split("#")[1] for k in s}:
            keys = sorted(k for k, v in s.items() if v.get("repeat") == "inf" and k.endswith("#" + name))
            if keys:
                b0 = float(s[keys[0]]["begin"])
                out.update({k: float(s[k]["begin"]) - b0 for k in keys})
        return out
    oa, ob = offsets(sa), offsets(sb)
    for k in set(oa) & set(ob):
        if abs(oa[k] - ob[k]) > 0.01:
            problems.append(f"{step}: {k} phase offset {oa[k]:.3f} vs {ob[k]:.3f}")
n = sum(len(v) for v in ma.values())
print(f"motion: {n} animations in {len(ma)} steps, {len(problems)} differences")
for p in problems[:30]:
    print("  ", p)
sys.exit(0 if not diff and not problems else 1)
