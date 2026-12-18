# First-fit cost model (ms on the reference Mac, 1080x1920 frame) checked against measured medians. python3 -I fit.py
import json, os, re
here = os.path.dirname(os.path.abspath(__file__))
def area(n):
    k = n["kind"]
    if k in ("rect", "gradient", "image"): x, y, w, h = n["x"], n["y"], n["w"], n["h"]
    elif k == "ellipse": x, y, w, h = n["cx"] - n["rx"], n["cy"] - n["ry"] * 0.5625, 2 * n["rx"], 2 * n["ry"] * 0.5625
    elif k == "path": xs = [v for c in n["d"] for v in c[1::2]]; ys = [v for c in n["d"] for v in c[2::2]]; x, y, w, h = min(xs), min(ys), max(xs) - min(xs), max(ys) - min(ys)
    elif k == "poly": xs = [p[0] for p in n["pts"]]; ys = [p[1] for p in n["pts"]]; x, y, w, h = min(xs), min(ys), max(xs) - min(xs), max(ys) - min(ys)
    else: return 1.0
    return max(0.0, min(x + w, 1) - max(x, 0)) * max(0.0, min(y + h, 1) - max(y, 0))
EFF = {"bloom": 100, "grain": 110, "posterize": 25, "vignette": 20, "scanlines": 12}
def cost(s):
    t = 130.0
    for n in s["nodes"]:
        k = n["kind"]; a = 12 * area(n)
        if k in ("rect", "gradient", "ellipse", "image"): t += a
        elif k == "poly": t += a + 0.4 * len(n["pts"])
        elif k == "path":
            c = len(n["d"]); t += a + (15 + 0.02 * c * c if n.get("stroke") else 0.22 * c)
        elif k == "pixelGrid": t += 0.0015 * len(n["rows"]) * len(n["rows"][0])
        elif k == "particles": t += n["count"] * 0.20 * (n["size"] / 0.1) ** 2
        elif k == "text": t += 0.5
    for e in s.get("effects", []): t += EFF[e["kind"]]
    return t
meas = {}
for f in ("m1", "m2"):
    for l in open("/tmp/r4-scratch/%s.txt" % f):
        m = re.match(r"\| (\S+) \| .*? \| (\d+) / (\d+) \|", l)
        if m: meas[m.group(1)] = (int(m.group(2)), int(m.group(3)))
meas.update({"D_8000_points": (10949, 12132), "H_400_gradients": (4588, 5053), "L_combined": (9760, 10530)})
print("| scene | estimate ms | measured median / worst ms | estimate >= worst |\n|---|---|---|---|")
under = 0
for name, (med, worst) in sorted(meas.items()):
    p = os.path.join(here, name + ".json")
    if not os.path.exists(p) or name.startswith("Z"): continue
    e = cost(json.load(open(p))); ok = e >= worst
    under += (not ok)
    print("| %s | %d | %d / %d | %s |" % (name, e, med, worst, "yes" if ok else "NO"))
print("underestimates:", under)
