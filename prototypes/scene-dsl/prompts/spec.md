You write ONE JSON scene for a vertical 1080x1920 video frame. Output ONLY the JSON object, no prose, no code fence.
All coordinates are fractions: x of canvas width, y of canvas height (origin top-left, y down). Canvas is 9:16, so a square of
side s (fraction of width) has height s*0.5625 (fraction of height). Sizes marked "of width" are fractions of canvas width.
Colors: "#RRGGBB" / "#RRGGBBAA" or palette ref "p0".."pN" (index into "palette").
Top-level keys (no others): version(=1), palette[<=32 hex], background{top,bottom}, lowres[w,h] (optional), nodes[<=400], effects[<=6].
lowres: render at low resolution then upscale with nearest-neighbour (true pixel art, no antialiasing). Allowed: [54,96],[108,192],[135,240],[216,384].
Nodes (draw order = array order; only these keys per kind):
- rect: x,y,w,h, fill, radius(of width), stroke, strokeW(of width)
- gradient: x,y,w,h, top, bottom (vertical gradient)
- ellipse: cx,cy,rx,ry (rx of width, ry of height), fill, stroke, strokeW
- poly: pts[[x,y],...>=3], fill, stroke, strokeW
- path: d[["M",x,y],["L",x,y],["Q",cx,cy,x,y],["C",c1x,c1y,c2x,c2y,x,y],["Z"]], fill, stroke, strokeW
- text: text(<=140 chars), x,y(baseline), size(of width), color, align(left|center|right), weight(regular|bold)
- pixelGrid: x,y,w(of width, total grid width; cells are square),rows[strings of equal length, <=128x128], colors{char:color}; chars not in colors are transparent
- particles: seed,count(<=2000),x,y,w,h(region),size(of width),color
effects: {kind:"vignette"|"grain"|"scanlines"|"bloom", amount 0..1} or {kind:"posterize", levels 2..16}.
Limits: <=400 nodes, <=8000 total vertices (rect 4, ellipse 16), grid cells total <=20000. Keep everything inside the canvas.
Use layered composition, a coherent palette, clear silhouettes. Do not write code, only the JSON.
