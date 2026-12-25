"""The panel everything is set into: chart windows, slots, keys and glass rails. One unit is 100 points, the wall lies at z = 0.
As in plant.py each part is pictured on a pale and on a dark ground, and pack.swift works out what can be seen through.
blender -b -P panel.py -- --what window --out <folder> [--night 1] [--px 200]"""
import os, sys; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from kit import *

NIGHT = option("--night") == "1"; OUT = option("--out"); PX = float(option("--px", 200)); tag = "-night" if NIGHT else ""
os.makedirs(OUT, exist_ok=True); start(exposure=0.45 if not NIGHT else 1.05); rig(NIGHT)
PALE, DARK = ((0.80, 0.84, 0.80), (0.16, 0.17, 0.165)) if not NIGHT else ((0.17, 0.20, 0.19), (0.018, 0.030, 0.025))
base = ground(PALE); metal = brass(polish=0.14, spin=0.75); fine = brass("Fine", turned=False, polish=0.12, worn=0.3); slot = plain("Slot", (0.02, 0.014, 0.008), 0.6)
def take(name, w, h):
    for k, c in enumerate((PALE, DARK)):
        base.data.materials.clear(); base.data.materials.append(plain("Ground%d" % k, c, 0.45)); ortho(w, h, PX); shoot(os.path.join(OUT, "%s%s-%d.png" % (name, tag, k)))
        shown = [o for o in bpy.data.objects if o.type == "MESH" and o != base and (o.visible_camera or o.name.startswith("Flag")) and not o.hide_render]
        for o in shown: o.hide_render = True
        ortho(w, h, 40); shoot(os.path.join(OUT, "%s%s-g%d.png" % (name, tag, k)))
        for o in shown: o.hide_render = False
def clean(objects): [bpy.data.objects.remove(o, do_unlink=True) for o in objects]

def outline(w, h, r, steps=10):
    """A rounded rectangle, corner by corner, with the way out from each point."""
    p = []
    for cx, cy, a0 in ((w / 2 - r, h / 2 - r, 0), (-w / 2 + r, h / 2 - r, 90), (-w / 2 + r, -h / 2 + r, 180), (w / 2 - r, -h / 2 + r, 270)):
        for k in range(steps + 1): a = math.radians(a0 + 90 * k / steps); p.append((cx + r * math.cos(a), cy + r * math.sin(a), math.cos(a), math.sin(a)))
    return p
def surround(name, w, h, r, profile, mat, steps=12):
    """A moulding that runs round a rounded rectangle. The profile gives the height for each step outwards from its edge."""
    p, n = outline(w, h, r, steps), len(profile); v = [(x + nx * a, y + ny * a, z) for x, y, nx, ny in p for a, z in profile]; m = len(p)
    return add(name, v, [(i * n + j, i * n + j + 1, (i + 1) % m * n + j + 1, (i + 1) % m * n + j) for i in range(m) for j in range(n - 1)], mat, 38)
def sheet(name, w, h, r, z, mat): p = outline(w, h, r); return add(name, [(x, y, z) for x, y, _, _ in p], [tuple(range(len(p)))], mat, 0)
def paper(name, color, rough=0.75, grain=0.05):
    m = Mat(name); at = m.coords(); f = m.noise(at, 90, 5, 0.75); m.set(Roughness=rough); m.t.links.new(m.mix(m.range(f, 0.3, 0.7, 0.0, grain), color, tuple(v * 0.7 for v in color)).outputs[2], m.b.inputs["Base Color"]); m.link(m.bump(f, 0.0006), 0, m.b, "Normal"); return m.m

SHEET = linear(0xF6F6EE) if not NIGHT else (0.0035, 0.0065, 0.0055); WALL = linear(0xE4ECE5) if not NIGHT else linear(0x15231E)
for what in option("--what").split(","):
    if what == "window":                                 # what a chart is seen through: a drawn brass frame, and paper by day or black glass at night
        W, H, R = 1.8, 1.0, 0.045; f = surround("Frame", W, H, R, soften([(0.000, 0.004), (0.000, 0.030), (0.010, 0.046), (0.024, 0.046), (0.030, 0.036), (0.040, 0.036), (0.046, 0.022), (0.046, 0.0)], 0.005), fine)
        s = sheet("Sheet", W + 0.01, H + 0.01, R, 0.003, paper("Paper", SHEET) if not NIGHT else plain("Pane", SHEET, 0.25)); take("window", W + 0.40, H + 0.40); clean([f, s])
    if what == "slot":                                   # the same for small things: pressed into the wall, with a softly rolled edge
        W, H, R = 0.9, 0.5, 0.030; f = surround("Lip", W, H, R, [(0.0, 0.002), (0.003, 0.013), (0.009, 0.019), (0.016, 0.017), (0.024, 0.009), (0.034, 0.003), (0.046, 0.0)], paint("Wall", tuple(v * 0.94 for v in WALL), 0.34))
        s = sheet("Sheet", W + 0.01, H + 0.01, R, 0.002, paper("Paper", SHEET, grain=0.03) if not NIGHT else plain("Pane", SHEET, 0.25)); take("slot", W + 0.24, H + 0.24); clean([f, s])
    if what == "bezel":                                  # a small window: the same opening with one fine bead of brass round it
        W, H, R, t = 0.9, 0.5, 0.030, 0.017; f = surround("Rim", W, H, R, soften([(0.0, 0.002), (0.0, 0.011), (0.003, 0.015), (t - 0.005, 0.015), (t, 0.008), (t, 0.0)], 0.0025, 6), fine)
        s = sheet("Sheet", W + 0.01, H + 0.01, R, 0.002, paper("Paper", SHEET, grain=0.03) if not NIGHT else plain("Pane", SHEET, 0.25)); take("bezel", W + 0.24, H + 0.24); clean([f, s])
    if what == "recess":                                 # a hollow punched into the panel: its near walls lie in shadow, the far ones catch the light
        W, H, R, D = 0.9, 0.5, 0.030, 0.036; wall = paint("Wall", tuple(v * 0.94 for v in WALL), 0.34)
        f = surround("Hollow", W, H, R, soften([(0.0, -D), (0.0, 0.0), (1.2, 0.0)], 0.007), wall); s = sheet("Sheet", W + 0.01, H + 0.01, R, 0.002 - D, paper("Paper", SHEET, grain=0.03) if not NIGHT else plain("Pane", SHEET, 0.25))
        base.location.z = -1; ortho(W + 0.24, H + 0.24, PX); shoot(os.path.join(OUT, "recess%s-0.png" % tag))
        clean([f, s]); base.location.z = 0; base.data.materials.clear(); base.data.materials.append(wall); ortho(W + 0.24, H + 0.24, 40); shoot(os.path.join(OUT, "recess%s-g0.png" % tag))
    if what in ("key", "pressed"):                       # an enamel key, up and down
        W, H = 1.2, 0.5; c = linear(0xF6F9F3) if not NIGHT else linear(0x22362F); z = 0.045 if what == "key" else 0.014
        k = slab("Key", W, H, 0.0, z, 0.045, paint("Enamel", tuple(v * 0.93 for v in c), 0.26), 0.014 if what == "key" else 0.008); take(what, W + 0.30, H + 0.30); clean([k])
    if what == "tile":                                   # a white glazed tile, dyed by the app in the colour of what it stands for
        W, H = 1.2, 0.8; k = slab("Tile", W, H, 0.0, 0.040, 0.045, paint("Glaze", (0.74, 0.74, 0.74) if not NIGHT else (0.16, 0.16, 0.16), 0.20), 0.020); take("tile", W + 0.24, H + 0.24); clean([k])
    if what == "wall":                                   # the wall itself: stove enamel on sheet steel, pictured a little larger than the piece that is repeated
        base.data.materials.clear(); base.data.materials.append(paint("Wall", tuple(v * 0.94 for v in WALL), 0.38)); ortho(3.2, 3.2, PX); shoot(os.path.join(OUT, "wall%s.png" % tag))
    if what == "grain":                                  # powder coat close up. The noise runs round a ring in both directions, so the piece can be repeated without a seam
        N = 2.56; hidden = [o for o in bpy.data.objects if o.type == "MESH" and o != base]
        for o in hidden: o.hide_render = True
        w = bpy.context.scene.world.node_tree.nodes; b = next(n for n in w if n.type == "BACKGROUND"); was = tuple(b.inputs[0].default_value), b.inputs[1].default_value
        b.inputs[0].default_value = (0.74, 0.88, 1.0, 1); b.inputs[1].default_value = 0.55 if not NIGHT else 0.10
        def sun(name, high, round_, color, strength): l = bpy.data.lights.new(name, "SUN"); l.energy = strength; l.color = color; l.angle = math.radians(6); o = bpy.data.objects.new(name, l); bpy.context.collection.objects.link(o); d = Vector((-math.cos(high) * math.cos(round_), math.cos(high) * math.sin(round_), math.sin(high))); o.rotation_euler = (-d).to_track_quat("-Z", "Y").to_euler(); return o
        lamps = [sun("Sun", math.radians(32 if not NIGHT else 20), math.radians(50), (1.0, 0.94, 0.84) if not NIGHT else (1.0, 0.74, 0.46), 2.6 if not NIGHT else 2.2)]
        m = Mat("Coat"); c = m.node("ShaderNodeTexCoord"); xy = m.node("ShaderNodeSeparateXYZ"); m.link(c, "Object", xy, 0); turn = [m.math("MULTIPLY", (xy, k), 2 * math.pi / N) for k in (0, 1)]; r = N / (2 * math.pi)
        ring = [m.math("MULTIPLY", m.math(f, q), r) for q in turn for f in ("COSINE", "SINE")]; at = m.node("ShaderNodeCombineXYZ"); [m.link(ring[k], 0, at, k) for k in range(3)]
        def around(scale, detail, rough): n = m.noise(at, scale, detail, rough, "4D"); m.link(ring[3], 0, n, "W"); return n
        peel, fine = around(float(option("--peel", 78)), 1.5, 0.45), around(float(option("--fine", 175)), 2, 0.6)
        m.set(Base_Color=(*tuple(v * 0.94 for v in WALL), 1), Roughness=0.36); m.link(m.bump(fine, 0.0016, 1.0, m.bump(peel, 0.0050)), 0, m.b, "Normal")
        base.data.materials.clear(); base.data.materials.append(m.m); q = bpy.context.scene.cycles; q.use_denoising = False; q.use_adaptive_sampling = False; q.samples = int(option("--samples", 400)); ortho(N, N, PX); shoot(os.path.join(OUT, "grain%s.png" % tag))
        q.use_denoising = True; q.use_adaptive_sampling = True; clean(lamps); b.inputs[0].default_value, b.inputs[1].default_value = was
        for o in hidden: o.hide_render = False
    if what == "box":                                    # a tick box: a small hollow with a brass rim, and the glazed tile with its inlaid tick that sits in it
        W, R, D, px, w, t = 0.134, 0.026, 0.030, 4 * PX, 0.36, 0.013; wall = paint("Wall", tuple(v * 0.94 for v in WALL), 0.34); base.location.z = -1; tilt = 0.88
        s = sheet("Sheet", W + 0.01, W + 0.01, R, 0.002 - D, paper("Paper", SHEET, grain=0.03) if not NIGHT else plain("Pane", SHEET, 0.25))
        rim = surround("Rim", W, W, R, soften([(0.0, -D), (0.0, 0.007), (0.003, 0.010), (t - 0.004, 0.010), (t, 0.005), (t, -0.004)], 0.002, 6), fine); flange = surround("Flange", W + 2 * t, W + 2 * t, R + t, [(-0.001, 0.0), (1.2, 0.0)], wall); ortho(w, w, px); shoot(os.path.join(OUT, "box-off%s-0.png" % tag))
        c = linear(0x1F4F40 if not NIGHT else 0x2A5F50); made = [rim, flange, s, slab("Tile", 0.116, 0.116, 0.002 - D, 0.010, 0.021, paint("Enamel", tuple(v * (1.25 if not NIGHT else 1.1) for v in c), 0.18), 0.008)]
        a, b, e = (Vector(q) * tilt for q in ((-0.036, -0.001), (-0.010, -0.028), (0.037, 0.030))); h = 0.0083; n1, n2 = Vector((-(b - a).y, (b - a).x)).normalized(), Vector((-(e - b).y, (e - b).x)).normalized(); m = (n1 + n2) / (1 + n1.dot(n2))
        pts = [a - n1 * h, b - m * h, e - n2 * h, e + n2 * h, b + m * h, a + n1 * h]; k = len(pts); made.append(add("Tick", [(q.x, q.y, z) for z in (0.0095, 0.0130) for q in pts], [(6, 7, 10, 11), (7, 8, 9, 10)] + [(i, (i + 1) % k, k + (i + 1) % k, k + i) for i in range(k)], plain("White", (0.86, 0.88, 0.84), 0.3, coat=0.5), 0))
        shoot(os.path.join(OUT, "box-on%s-0.png" % tag)); clean(made); base.location.z = 0
    if what in ("proud", "right"):                       # the edge of a plate that stands a little proud of the wall: the sidebar's on the left, the inspector's on the right
        side = linear(0xD3DFD6 if what == "proud" else 0xE4ECE5) if not NIGHT else linear(0x0F1B17 if what == "proud" else 0x15231E); s = -1 if what == "proud" else 1; Z = 0.055
        wall, coat = paint("Wall", tuple(v * 0.94 for v in WALL), 0.38), paint("Coat", tuple(v * 0.94 for v in side), 0.38); base.data.materials.clear(); base.data.materials.append(wall); W, H = 1.2, 0.24
        profile = soften([(0.0, 0.0), (0.0, Z), (6.0, Z)], 0.016, 8); k = add("Plate", [(s * a, y, z) for a, z in profile for y in (-6, 6)], [(i * 2, i * 2 + 1, i * 2 + 3, i * 2 + 2) if s > 0 else (i * 2, i * 2 + 2, i * 2 + 3, i * 2 + 1) for i in range(len(profile) - 1)], coat, 50)
        ortho(W, H, PX); shoot(os.path.join(OUT, "%s%s-0.png" % (what, tag))); clean([k]); ortho(W, H, 40); shoot(os.path.join(OUT, "%s%s-g0.png" % (what, tag)))
        base.data.materials.clear(); base.data.materials.append(coat); base.location.z = Z; shoot(os.path.join(OUT, "%s%s-h0.png" % (what, tag))); base.location.z = 0
    if what in ("rail", "vessel"):                       # a glass tube along the panel, its brass ends, and a colourless grey filling that the app dyes in any colour
        big = what == "vessel"; L, R, z = (1.6, 0.145, 0.175) if big else (1.3, 0.045, 0.062); bore = R * (0.88 if big else 0.82); side = (0, math.pi / 2, 0); card("Strip", (0, 2.9, 4.4), (9, 0.55), (1, 0.98, 0.94) if not NIGHT else (1, 0.74, 0.46), 24 if not NIGHT else 2.4)
        def lay(o, x=0.0): o.location = (x, 0, z); o.rotation_euler = side; return o
        boards = [] if NIGHT else flags(False, R * (1.55 if big else 1.9), L)
        for name, full in ((what, False), ("wine" if big else "filling", True)):
            made = [lay(lathe("Outer", [(R, -L / 2), (R, L / 2)], clear("Glass"), 128, 60))]
            if full: g = 0.40 if not NIGHT else 0.26; made.append(lay(lathe("Liquid", [(0.0001, -L / 2), (bore, -L / 2), (bore, L / 2), (0.0001, L / 2)], liquid("Liquid", (g, g, g), 2 * bore, 0.30 if NIGHT else 0.02), 128, 60)))
            else: made.append(lay(lathe("Bore", [(bore, L / 2), (bore, -L / 2)], clear("Bore"), 128, 60)))
            cap = [(R * 0.99, 0.0), (R * 1.05, 0.0), (R * 1.07, 0.006), (R * 1.07, 0.030), (R * 1.03, 0.036), (R * 1.03, 0.052), (R * 1.10, 0.058), (R * 1.10, 0.090), (R * 0.98, 0.104), (0.0001, 0.108)] if big else [(R * 0.98, 0.0), (R * 1.16, 0.0), (R * 1.24, 0.008), (R * 1.24, 0.030), (R * 0.95, 0.042), (0.0001, 0.045)]
            for e in (-1, 1): o = lathe("End", soften(cap, 0.004), metal, 192); o.location = (e * (L / 2 - 0.02), 0, z); o.rotation_euler = (0, e * math.pi / 2, 0); made.append(o)
            take(name, L + (0.40 if big else 0.24), 0.60 if big else 0.26); clean(made)
        if big: o = lathe("Collar", soften([(R * 0.99, -0.014), (R * 1.055, -0.014), (R * 1.055, 0.014), (R * 0.99, 0.014)], 0.004), metal, 192); lay(o); take("collar", 0.24, 0.60); clean([o])
        clean(boards + [bpy.data.objects["Strip"]])
print("DONE", flush=True)
