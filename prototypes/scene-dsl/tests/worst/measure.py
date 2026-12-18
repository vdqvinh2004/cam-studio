# Runs scene-render on each scene N times with SCENE_TRACE and prints median/worst of the largest node and total frame time.
# usage: python3 -I measure.py <N> <glob-prefix...>  (run from prototypes/scene-dsl)
import subprocess, sys, re, glob, statistics, os
R = ".build/out/Products/Release/scene-render"
n = int(sys.argv[1]); files = sorted(sum((glob.glob("tests/worst/%s*.json" % p) for p in sys.argv[2:]), []))
print("| scene | node/effect max (median / worst ms) | frame total (median / worst ms) |\n|---|---|---|")
for f in files:
    tops, tots, status = [], [], "OK"
    for _ in range(n):
        o = subprocess.run([R, f, "/tmp/r4-scratch/m.png"], capture_output=True, text=True, env=dict(os.environ, SCENE_TRACE="1")).stdout
        if "REJECT" in o: status = o.strip(); break
        tr = re.search(r"TRACE (.*)", o); tot = re.search(r"total=(\d+)ms", o)
        vals = [float(x) for x in re.findall(r"=(\d+)ms", tr.group(1))] if tr else [0]
        tops.append(max(vals)); tots.append(float(tot.group(1)))
    name = os.path.basename(f)[:-5]
    if status != "OK": print("| %s | %s | |" % (name, status)); continue
    print("| %s | %d / %d | %d / %d |" % (name, statistics.median(tops), max(tops), statistics.median(tots), max(tots)))
