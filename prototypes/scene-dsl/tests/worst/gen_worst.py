# Generates worst-case scenes allowed by the planned SceneV1 caps (R-03). Deterministic (seeded). Run: python3 -I gen_worst.py
import json, random, os
random.seed(7)
here = os.path.dirname(os.path.abspath(__file__))
def w(name, nodes, effects=(), lowres=None):
    s = {"version": 1, "palette": ["#ff2040", "#20ff80", "#4060ff"], "background": {"top": "#000000", "bottom": "#202020"},
         "nodes": nodes, "effects": list(effects)}
    if lowres: s["lowres"] = lowres
    json.dump(s, open(os.path.join(here, name + ".json"), "w"))
def wild_path(cmds=256, fill="#ff204080", stroke=None, sw=0.05):
    d = [["M", random.random(), random.random()]]
    while len(d) < cmds - 1:
        d.append(["C"] + [round(random.uniform(-0.5, 1.5), 3) for _ in range(6)])
    d.append(["Z"])
    n = {"kind": "path", "d": d, "fill": fill}
    if stroke: n.update(stroke=stroke, strokeW=sw)
    return n
full = dict(x=0, y=0, w=1, h=1)
# A: one 256-command path, full canvas, fill + stroke, alpha
w("A_path256_fill_stroke", [wild_path(256, "#ff204080", "#20ff8080", 0.05)])
# A2: same, even-odd style heavy stroke only
w("A2_path256_thick_stroke", [dict(wild_path(256, None, "#20ff8080", 0.05), fill="#00000001")])
# B: 400 full-canvas alpha rects
w("B_400_rects", [dict(kind="rect", fill="#ff204040", **full) for _ in range(400)])
# C: 400 full-canvas ellipses fill+stroke
w("C_400_ellipses", [dict(kind="ellipse", cx=0.5, cy=0.5, rx=0.9, ry=0.9, fill="#20ff8040", stroke="#4060ff80", strokeW=0.05) for _ in range(400)])
# D: points cap: 10 paths x 256 cmds (7,650 points), full canvas fill+stroke
w("D_8000_points", [wild_path(256, "#ff204040", "#4060ff40", 0.02) for _ in range(10)])
# E: one 128x128 grid at full res; checker colours
rows = ["".join("ab"[(x + y) % 2] for x in range(128)) for y in range(128)]
w("E_grid128", [{"kind": "pixelGrid", "x": 0, "y": 0, "w": 1, "rows": rows, "colors": {"a": "#ff2040", "b": "#4060ff"}}])
# F: 2000 particles, big
w("F_2000_particles", [{"kind": "particles", "seed": 1, "count": 2000, "x": 0, "y": 0, "w": 1, "h": 1, "size": 0.5, "color": "#20ff8040"}])
# H: 400 full-canvas gradients
w("H_400_gradients", [dict(kind="gradient", top="#ff2040", bottom="#4060ff", **full) for _ in range(400)])
# J: 400 text nodes, 140 chars, large
t = "W" * 140
w("J_400_text", [{"kind": "text", "text": t, "x": 0.5, "y": random.random(), "size": 0.2, "color": "#ffffff", "weight": "bold"} for _ in range(400)])
# K: 256-point polygon, 8 of them (2048 pts), fill+stroke
pts = lambda: [[random.random(), random.random()] for _ in range(256)]
w("K_polys256", [{"kind": "poly", "pts": pts(), "fill": "#ff204080", "stroke": "#20ff80", "strokeW": 0.05} for _ in range(31)])
# G: each effect alone and all
base = [dict(kind="rect", fill="#ff204080", x=0.1, y=0.1, w=0.8, h=0.8)]
for e in [{"kind": "vignette", "amount": 1}, {"kind": "bloom", "amount": 1}, {"kind": "grain", "amount": 1}, {"kind": "posterize", "levels": 2}, {"kind": "scanlines", "amount": 1}]:
    w("G_effect_" + e["kind"], base, [e])
w("G_effects_all6", base, [{"kind": "vignette", "amount": 1}, {"kind": "bloom", "amount": 1}, {"kind": "bloom", "amount": 1}, {"kind": "grain", "amount": 1}, {"kind": "posterize", "levels": 2}, {"kind": "scanlines", "amount": 1}])
# L: combined worst: D + E + F + all effects
w("L_combined", [wild_path(256, "#ff204040", "#4060ff40", 0.02) for _ in range(10)] + [{"kind": "pixelGrid", "x": 0, "y": 0, "w": 1, "rows": rows, "colors": {"a": "#ff2040", "b": "#4060ff"}}] + [{"kind": "particles", "seed": 1, "count": 2000, "x": 0, "y": 0, "w": 1, "h": 1, "size": 0.5, "color": "#20ff8040"}],
  [{"kind": "vignette", "amount": 1}, {"kind": "bloom", "amount": 1}, {"kind": "bloom", "amount": 1}, {"kind": "grain", "amount": 1}, {"kind": "posterize", "levels": 2}, {"kind": "scanlines", "amount": 1}])
# M: lowres worst: 216x384 with 400 big shapes + 128 grid
w("M_lowres_216", [dict(kind="ellipse", cx=0.5, cy=0.5, rx=0.9, ry=0.9, fill="#20ff8040", stroke="#4060ff80", strokeW=0.05) for _ in range(400)], lowres=[216, 384])
# Z: illegal reference (path 2600 cmds, 7.8k pts) the prototype measured at 30 s; must be refused by the cap
w("Z_illegal_path2600", [wild_path(2600, "#ffffff")])

# Sweeps for the cost model: path cmds x area scale (fill + stroke), fill-only, stroke-only, particle sizes, polys
def scaled_path(cmds, sc, fill, stroke, sw):
    n = wild_path(cmds, fill, stroke, sw * sc)
    for c in n["d"]:
        v = c[1:]
        c[1:] = [round(0.5 + (x - 0.5) * sc, 4) for x in v]
    return n
for cmds in (16, 32, 64, 128, 256):
    for sc in (1.0, 0.5, 0.25):
        w("S_path_c%d_a%d" % (cmds, int(sc * 100)), [scaled_path(cmds, sc, "#ff204080", "#20ff8080", 0.05)])
w("S_path_c256_fillonly", [scaled_path(256, 1.0, "#ff204080", None, 0.05)])
w("S_path_c256_strokeonly", [dict(scaled_path(256, 1.0, None, "#20ff8080", 0.05), fill=None)] if False else [{"kind": "path", "d": wild_path(256)["d"], "stroke": "#20ff8080", "strokeW": 0.05}])
w("S_path_c256_thinstroke", [{"kind": "path", "d": wild_path(256)["d"], "fill": "#ff204080", "stroke": "#20ff8080", "strokeW": 0.004}])
for size in (0.5, 0.2, 0.1, 0.05):
    w("S_particles_s%d" % int(size * 100), [{"kind": "particles", "seed": 1, "count": 2000, "x": 0, "y": 0, "w": 1, "h": 1, "size": size, "color": "#20ff8040"}])
w("S_poly_p256_x1", [{"kind": "poly", "pts": pts(), "fill": "#ff204080", "stroke": "#20ff80", "strokeW": 0.05}])
w("S_gradient_x1", [dict(kind="gradient", top="#ff2040", bottom="#4060ff", **full)])
w("S_rect_x1", [dict(kind="rect", fill="#ff204080", **full)])
w("S_ellipse_x1", [dict(kind="ellipse", cx=0.5, cy=0.5, rx=0.9, ry=0.9, fill="#20ff8040", stroke="#4060ff80", strokeW=0.05)])
