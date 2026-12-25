"""The rest of the plant. One unit is 100 points, and whatever the part is fixed to lies at z = 0.
Every part is pictured twice, on a pale ground and a dark one, and the bare grounds as well; pack.swift works out from them how much of it can be seen through.
blender -b -P plant.py -- --what tube --out <folder> [--night 1] [--px 400] [--on 0|1]"""
import os, sys; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bmesh, kit
from mathutils import Matrix
from kit import *

NIGHT = option("--night") == "1"; OUT = option("--out"); WHAT = option("--what"); PX = float(option("--px", 400)); tag = "-night" if NIGHT else ""
os.makedirs(OUT, exist_ok=True); start(exposure=0.45 if not NIGHT else 1.05); rig(NIGHT)
PALE, DARK = ((0.80, 0.84, 0.80), (0.16, 0.17, 0.165)) if not NIGHT else ((0.17, 0.20, 0.19), (0.018, 0.030, 0.025))
base = ground(PALE); LIE = (-math.pi / 2, 0, 0)          # turns a lathe's upright axis to run up the picture
HUES = {"cpu": (0xE5481A, 0xF76A45), "memory": (0x2E80C4, 0x3F7DBE), "gpu": (0x6A3DA6, 0xA883F2), "energy": (0xAE7A22, 0xB9931C), "disk": (0x9E1C46, 0xA8505F), "network": (0x2A9663, 0x40B081)}
def hue(n): return linear(HUES[n][1 if NIGHT else 0])
def take(name, w, h, cx=0.0, cy=0.0):
    for k, c in enumerate((PALE, DARK)):
        if option("--on") and int(option("--on")) != k: continue
        base.data.materials.clear(); base.data.materials.append(plain("Ground%d" % k, c, 0.45)); ortho(w, h, PX, cx, cy); shoot(os.path.join(OUT, "%s%s-%d.png" % (name, tag, k)))
        shown = [o for o in bpy.data.objects if o.type == "MESH" and o != base and (o.visible_camera or o.name.startswith("Flag")) and not o.hide_render]
        for o in shown: o.hide_render = True
        ortho(w, h, 40, cx, cy); shoot(os.path.join(OUT, "%s%s-g%d.png" % (name, tag, k)))
        for o in shown: o.hide_render = False
def lay(o, x, y, z, turn=None): o.location = (x, y, z); o.rotation_euler = turn or LIE; return o
def through(c, k): return tuple(min(0.985, v ** k) for v in c)
SHINE = float(option("--shine", 0.35))                   # how brightly the liquids glow at night
def dye(c, day, night=1.5): return through(c, night if NIGHT else day)

def strip(upright, wide=1.0):
    """A round glass only mirrors what lies square to it, so each way of lying gets a long lamp of its own."""
    k = 1.0 if not NIGHT else 0.10; warm, cool = ((1.0, 0.98, 0.94), (0.88, 0.96, 1.0)) if not NIGHT else ((1.0, 0.74, 0.46), (0.5, 0.75, 1.0))
    if upright: card("Strip", (-2.9, 0, 4.4), (9, 0.55 * wide), warm, 20 * k, 0.05 if wide > 1 else None); card("Edge", (4.4, 0, 1.7), (9, 0.5), cool, 7 * k)
    else: card("Strip", (0, 2.9, 4.4), (9, 0.55 * wide), warm, 24 * k, 0.05 if wide > 1 else None); card("Edge", (0, -4.4, 1.7), (9, 0.5), cool, 6 * k)
def moulding(name, length, profile, mat, y, x=0.0):
    """A length of brass drawn through a die: the profile gives its height for each step across."""
    n = len(profile); v = [(x + s * length / 2, y + a, z) for s in (-1, 1) for a, z in profile]; f = [(i, i + 1, n + i + 1, n + i) for i in range(n - 1)] + [tuple(range(n - 1, -1, -1)), tuple(range(n, 2 * n))]
    o = add(name, v, f, mat, 35); b = o.modifiers.new("Bevel", "BEVEL"); b.width = 0.006; b.segments = 3; b.limit_method = "ANGLE"; b.angle_limit = math.radians(60); return o

metal = brass(polish=0.14, spin=0.75); fine = brass("Fine", turned=False, polish=0.12, worn=0.3); slot = plain("Slot", (0.02, 0.014, 0.008), 0.6)

def real_light(clamp=20):
    """Light goes through glass and liquid the way it does, bent, gathered and dyed, instead of straight on. Slower, but a round glass needs it."""
    c = bpy.context.scene.cycles; c.caustics_refractive = c.caustics_reflective = True; c.blur_glossy = 0.3; c.sample_clamp_indirect = clamp; kit.see_through = lambda m, dim=0.94: m
def body(name, thru, depth, shine=0.0, lamp=None):
    """A liquid by what it swallows: `thru` is the light left after `depth` of it. How far a face of it bends light is written on the face as "bend", as one
    side touches glass and another air. shine: how brightly it glows; lamp: (where, how far it reaches, near, far) makes it glow more near one place."""
    m = Mat(name); sigma = [-math.log(max(v, 0.002)) / depth for v in thru]; top = max(sigma) * 1.02 + 1e-6; m.set(Base_Color=(1, 1, 1, 1), Roughness=0.0, Transmission_Weight=1.0)
    a = m.node("ShaderNodeAttribute"); a.attribute_name = "bend"; m.link(a, "Fac", m.b, "IOR"); kit.see_through(m, 1.0)
    v = m.node("ShaderNodeVolumeAbsorption"); v.inputs["Color"].default_value = (*[1 - x / top for x in sigma], 1); v.inputs["Density"].default_value = top
    if shine:
        q = max(thru); e = m.node("ShaderNodeEmission"); e.inputs[0].default_value = (*[x / q for x in thru], 1); e.inputs[1].default_value = shine / depth
        if lamp:
            at = m.node("ShaderNodeNewGeometry"); d = m.node("ShaderNodeVectorMath", operation="SUBTRACT"); m.link(at, "Position", d, 0); d.inputs[1].default_value = lamp[0]; k = m.node("ShaderNodeVectorMath", operation="DIVIDE"); m.link(d, 0, k, 0); k.inputs[1].default_value = lamp[1]
            n = m.node("ShaderNodeVectorMath", operation="LENGTH"); m.link(k, 0, n, 0); r = m.node("ShaderNodeMapRange", interpolation_type="SMOOTHERSTEP"); m.link(n, "Value", r, 0); [setattr(r.inputs[i + 1], "default_value", x) for i, x in enumerate((0.0, 1.0, shine / depth * lamp[2], shine / depth * lamp[3]))]; m.link(r, 0, e, 1)
        s = m.node("ShaderNodeAddShader"); m.link(v, 0, s, 0); m.link(e, 0, s, 1); v = s
    m.link(v, 0, m.out, "Volume"); return m.m
GLASS, AIR, LIKE = 1.36 / 1.5, 1.36, 1.004              # how a liquid bends light against each of these
def bends(o, value):
    a = o.data.attributes.new("bend", "FLOAT", "FACE"); a.data.foreach_set("value", [value(p) for p in o.data.polygons]); return o

def gauge(level, H, R, color, z=0.105, ends=True, turn=None, tilt=20.0, climb=0.45, dyed=(1.05, 1.0), shine=0.25):
    """A gauge glass lying up the picture: a thick tube, a brass ferrule at either end, and a column of liquid seen from a little above, so that its surface shows.
    In so narrow a glass the liquid climbs the wall and its surface is nearly half a ball."""
    r = R * 0.80; t = math.tan(math.radians(tilt)); made = [lay(lathe("Outer", [(R, -H / 2), (R, H / 2)], clear("Glass"), 128, 60), 0, 0, z, turn)]; y = -H / 2 + H * level
    def curve(q): return climb * r * (1 - math.sqrt(1 - (0.96 * q) ** 2)) / (1 - math.sqrt(1 - 0.96 ** 2))
    def tip(o):
        for v in o.data.vertices:
            if -H / 2 + 0.01 < v.co.z < H / 2 - 0.01: v.co.z += t * v.co.y
        return o
    if level < 1: made.append(lay(tip(lathe("Bore", [(r, H / 2), (r, y + curve(1) if level > 0 else -H / 2)], clear("Bore"), 128, 60)), 0, 0, z, turn))
    if level > 0:
        l = lathe("Liquid", [(0.0001, -H / 2), (r, -H / 2)] + [(r * q, y + curve(q)) for q in (1, 0.985, 0.96, 0.92, 0.86, 0.76, 0.62, 0.45, 0.25, 0.002)], None, 128, 70); bends(l, lambda p: AIR if p.center.z > y - 0.02 else GLASS); tip(l)
        l.data.materials.append(body("Liquid", through(color, dyed[1 if NIGHT else 0]), 2 * r, shine if NIGHT else 0.02)); made.append(lay(l, 0, 0, z, turn))
    if ends:
        for e in (-1, 1):
            f = lathe("Ferrule", soften([(R * 0.98, 0.0), (R * 1.10, 0.0), (R * 1.16, 0.012), (R * 1.16, 0.034), (R * 1.08, 0.040), (R * 1.08, 0.075), (R * 1.2, 0.080), (R * 1.2, 0.14)], 0.004), metal, 128); made.append(lay(f, 0, e * (H / 2 - 0.075), z, (-math.pi / 2 * e, 0, 0)))
    return made

if WHAT == "tube":                                       # one core, empty and with the liquid half way
    H, R = 1.30, 0.062; real_light(); strip(True, 1.8)
    if not NIGHT: flags(True, 0.115, H - 0.10)
    for name, l in (("tube-empty", 0.0), ("tube-level", 0.5)):
        made = gauge(l, H, R, hue("cpu")); take(name, 0.44, H + 0.34); [bpy.data.objects.remove(o, do_unlink=True) for o in made]
if WHAT == "rail":                                       # the brass bar a row of glasses stands between
    b = slab("Rail", 1.6, 0.085, 0.02, 0.185, 0.02, fine, 0.012); [screw(x, 0, 0.185, 0.020, a, fine, slot) for x, a in ((-0.75, 0.6), (0.75, 1.9))]; take("rail", 1.84, 0.32)
if WHAT == "lamp":                                       # a jewelled pilot lamp, dark and lit
    c = hue("gpu"); hot = linear(int(option("--hot", "9A2CFF"), 16)); body = lathe("Bezel", soften([(0.104, 0.0), (0.108, 0.030), (0.108, 0.042), (0.100, 0.052), (0.092, 0.054), (0.086, 0.046), (0.082, 0.030), (0.080, 0.012)], 0.003), metal, 192)
    v, f = [], []; rings = [(0.083, 0.030), (0.066, 0.060), (0.040, 0.077), (0.0, 0.083)]; n = 12
    for i, (r, z) in enumerate(rings): v += [(r * math.cos(2 * math.pi * (k + 0.5 * (i % 2)) / n), r * math.sin(2 * math.pi * (k + 0.5 * (i % 2)) / n), z) for k in range(n)] if r else [(0, 0, z)]
    for i in range(2):
        for k in range(n):
            a, b_, c0, d = i * n + k, i * n + (k + 1) % n, (i + 1) * n + k, (i + 1) * n + (k + 1) % n
            f += [(a, b_, c0), (b_, d, c0)] if i % 2 == 0 else [(a, b_, d), (a, d, c0)]
    f += [(2 * n + k, 2 * n + (k + 1) % n, 3 * n) for k in range(n)]; v += [(0.083 * math.cos(2 * math.pi * k / n), 0.083 * math.sin(2 * math.pi * k / n), 0.020) for k in range(n)]; q = 3 * n + 1
    f += [(q + k, q + (k + 1) % n, (k + 1) % n, k) for k in range(n)] + [tuple(q + n - 1 - k for k in range(n))]; jewel = add("Jewel", v, f, None, 0)
    back = lathe("Back", [(0.082, 0.012), (0.05, 0.004), (0.0001, 0.003)], plain("Mirror", (0.75, 0.72, 0.78), 0.25, 1.0), 64)
    for name, on in (("lamp-off", 0), ("lamp-on", 1)):
        g = Mat("Jewel%d" % on); g.set(Base_Color=(*through(hot if on else c, float(option("--tint", 0.25)) if on else 0.55), 1), Roughness=0.03, IOR=1.55, Transmission_Weight=1.0); see_through(g, 0.8); jewel.data.materials.clear(); jewel.data.materials.append(g.m)
        if on:
            e = Mat("Hot"); at = e.node("ShaderNodeTexCoord"); d = e.node("ShaderNodeVectorMath", operation="LENGTH"); e.link(at, "Object", d, 0); e.set(Base_Color=(0, 0, 0, 1), Emission_Color=(*hot, 1))
            k = e.node("ShaderNodeValToRGB"); e.t.links.new(e.math("MULTIPLY", (d, 1), 1 / 0.080).outputs[0], k.inputs[0]); core, rim = float(option("--core", 3 if not NIGHT else 2.4)), float(option("--rim", 0.26 if not NIGHT else 0.2)); r_ = k.color_ramp; r_.interpolation = "EASE"
            for i, (at_, val) in enumerate(((0.0, 1.0), (0.16, 0.9), (0.55, 0.16), (1.0, rim / core))): el = r_.elements[i] if i < 2 else r_.elements.new(at_); el.position = at_; el.color = (val, val, val, 1)
            e.link(e.math("MULTIPLY", k, core), 0, e.b, "Emission Strength"); back.data.materials.clear(); back.data.materials.append(e.m)
        if option("--fill") and option("--fill") != name: continue
        take(name + option("--as", ""), 0.44, 0.44)
if WHAT == "plate":                                      # a stove-enamelled plate with a screw in each corner
    c = linear(0xF4F7F1 if not NIGHT else 0x1D2F29); p = paint("Enamel", tuple(v * 0.92 for v in c), 0.30); slab("Plate", 1.6, 1.2, 0.0, 0.055, 0.06, p, 0.016)
    for i, (x, y) in enumerate(((-1, 1), (1, 1), (1, -1), (-1, -1))): screw(x * 0.72, y * 0.52, 0.055, 0.026, [0.5, 1.9, 1.2, 2.7][i], fine, slot)
    take("plate", 2.1, 1.7)
if WHAT == "jar":                                        # a battery jar: flat in front, thick at the edges, a brass collar round the neck. Four liquids stand on each other in it
    W, H, D = 1.5, 1.9, 0.46; which = option("--fill", "empty,wired,apps,compressed,cached,cap,pair").split(","); BLUES = {"wired": (0x143F66, 0x9FC6E8), "apps": (0x2874B2, 0x6FA6DA), "compressed": (0x518DC7, 0x3F7DBE), "cached": (0x7EA9D2, 0x2A5684)}
    GLOWS = {"wired": (0.52, 1.5), "apps": (0.36, 1.3), "compressed": (0.28, 1.1), "cached": (0.18, 1.1)}; DEEP = {"wired": 0.62, "apps": 0.62, "compressed": 0.62, "cached": 0.62}
    slab("Outer", W, H, 0.02, 0.02 + D, 0.11, clear("Glass", dim=0.97), 0.05, 16)
    for n in ("Glow", "Ceiling") if NIGHT else (): o = bpy.data.objects[n]; o.visible_glossy = o.visible_transmission = False      # the flat faces would throw the whole room's glow back as a haze
    bead = [(0.026 * math.cos(math.radians(a)), D + 0.052 + 0.026 * math.sin(math.radians(a))) for a in range(180, -1, -15)]; strip(False)      # the lid: a bead, a hollow and a lip, with a screw at either end
    k = 1.0 if not NIGHT else 0.2; card("Side", (-4.4, 0, 1.9), (9, 0.6), (1.0, 0.98, 0.94) if not NIGHT else (1.0, 0.74, 0.46), 14 * k, 0.05); card("Far side", (4.6, 0, 1.5), (9, 0.6), (0.88, 0.96, 1.0) if not NIGHT else (0.5, 0.75, 1.0), 6 * k, 0.05)
    moulding("Lid", W + 0.07, [(-0.052, 0.0), (-0.052, D + 0.030)] + [(-0.046 + 0.4 * a, z - 0.018) for a, z in bead][3:-3] + [(-0.026, D + 0.030)] + bead[1:-1] + [(0.030, D + 0.040), (0.040, D + 0.034), (0.050, D + 0.020), (0.050, 0.0)], fine, H / 2 - 0.018)
    for e in (-1, 1): box("Lug", e * (W / 2 + 0.010), H / 2 - 0.018, D / 2 + 0.040, 0.105, 0.126, D + 0.08, fine, 0.014); screw(e * (W / 2 + 0.010), H / 2 - 0.018, D + 0.080, 0.032, 0.7 if e < 0 else 2.2, fine, slot)
    w, h, z0, z1 = W - 0.13, H - 0.13, 0.085, 0.02 + D - 0.065; d = z1 - z0; zc = (z0 + z1) / 2; TILT = math.tan(math.radians(15)); FOOT = -h / 2; rb = 0.07
    def ring(inset, radius=0.045, steps=8):
        """The inside of the jar from above, `inset` in from its walls."""
        a, b, r = w / 2 - inset, d / 2 - inset, max(radius - inset, 0.004)
        return [(cx + r * math.cos(math.radians(a0 + 90 * k / steps)), cz + r * math.sin(math.radians(a0 + 90 * k / steps))) for cx, cz, a0 in ((a - r, b - r, 0), (-a + r, b - r, 90), (-a + r, -b + r, 180), (a - r, -b + r, 270)) for k in range(steps + 1)]
    INSETS = [0, 0.002, 0.005, 0.009, 0.014, 0.021, 0.030, 0.045, 0.07, 0.11, 0.155]
    def surface(level, inset, z, climb): return level + climb * math.exp(-inset / 0.024) - TILT * z      # it climbs the walls a little, and is seen from a little above
    def shell(name, rows, kinds, mat, close=(True, True), inward=False):
        n = len(rows[0]); F = [(i * n + k, i * n + (k + 1) % n, (i + 1) * n + (k + 1) % n, (i + 1) * n + k) for i in range(len(rows) - 1) for k in range(n)]; K = [kinds[i] for i in range(len(rows) - 1) for k in range(n)]
        if close[0]: F.append(tuple(reversed(range(n)))); K.append(kinds[0])
        if close[1]: F.append(tuple(range((len(rows) - 1) * n, len(rows) * n))); K.append(kinds[-1])
        o = add(name, [(x, y, z + zc) for r in rows for x, y, z in r], F, mat, 60); bm = bmesh.new(); bm.from_mesh(o.data); at = bm.faces.layers.float.new("bend")
        for f, k in zip(bm.faces, K): f[at] = k
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces); f = max(bm.faces, key=lambda f: f.calc_center_median().x)
        if (f.normal.x > 0) == inward: bmesh.ops.reverse_faces(bm, faces=bm.faces)
        bm.to_mesh(o.data); bm.free(); q = o.modifiers.new("Flat", "WEIGHTED_NORMAL"); q.weight = 100; q.keep_sharp = True; return o      # large faces stay flat
    def fill(name, low, high, above, climb):
        """One liquid from `low` (None: the foot of the jar) to `high`. above: how it bends light against what stands on it."""
        rows, kinds = [], []
        if low is None:
            for a in (0.155, 0.11, 0.09): rows.append([(x, FOOT, z) for x, z in ring(a)]); kinds.append(GLASS)
            for k in range(7): t = math.pi / 2 * k / 6; rows.append([(x, FOOT + rb * (1 - math.cos(t)), z) for x, z in ring(rb * (1 - math.sin(t)))]); kinds.append(GLASS)
        else:
            for a in reversed(INSETS): rows.append([(x, surface(low, a, z, 0.004) - 0.003, z) for x, z in ring(a)]); kinds.append(LIKE)
            kinds[-1] = GLASS
        for a in INSETS: rows.append([(x, surface(high, a, z, climb), z) for x, z in ring(a)]); kinds.append(above)
        c = through(linear(BLUES[name][1 if NIGHT else 0]), GLOWS[name][1] if NIGHT else DEEP[name]); lamp = ((-0.1, FOOT - 0.1, 0.1), (1.61, 1.92, 3.3), 1.42, 0.46)      # at night as if a small lamp stood below the foot
        return shell("Fill", rows, kinds, body("Fill", c, 0.40, GLOWS[name][0] if NIGHT else 0.03, lamp if NIGHT else None))
    def air(above):
        """What is left of the inside, open where the liquid begins."""
        rows = [[(x, above(z), z) for x, z in ring(0)]] if above else [[(x, FOOT + rb * (1 - math.sin(a)), z) for x, z in ring(rb * (1 - math.cos(a)))] for a in [math.pi / 2 * (6 - k) / 6 for k in range(7)]]
        rows += [[(x, h / 2 - 0.03, z) for x, z in ring(0)], [(x, h / 2, z) for x, z in ring(0.03)]]; return shell("Bore", rows, [0] * len(rows), clear("Bore"), (above is None, True), True)
    LEVEL = -h / 2 + h * float(option("--level", 0.70))
    for name in which:
        if name == "empty": made = [air(None)]
        elif name == "cap": made = [fill("cached", None, LEVEL, AIR, 0.030), air(lambda z: surface(LEVEL, 0, z, 0.030) + 0.002)]
        elif name == "pair": made = [fill("apps", None, LEVEL, LIKE, 0.004), fill("compressed", LEVEL, h / 2 - 0.004, GLASS, 0.0)]
        else: made = [fill(name, None, h / 2 - 0.004, GLASS, 0.0)]
        take("jar-" + name, W + 0.70, H + 0.60); [bpy.data.objects.remove(o, do_unlink=True) for o in made]
if WHAT == "pipe":                                       # a length of glass pipe between two union nuts, lying across the picture
    L, R, z = 1.1, 0.052, 0.10; side = (0, math.pi / 2, 0); lay(lathe("Outer", [(R, -L / 2), (R, L / 2)], clear("Glass"), 128, 60), 0, 0, z, side); lay(lathe("Bore", [(R * 0.78, L / 2), (R * 0.78, -L / 2)], clear("Bore"), 128, 60), 0, 0, z, side)
    for e in (-1, 1):
        nut = lathe("Nut", [(0.0001, 0), (0.082, 0), (0.082, 0.075), (0.0001, 0.075)], fine, 6, 20); b = nut.modifiers.new("Bevel", "BEVEL"); b.width = 0.007; b.segments = 4; lay(nut, e * (L / 2 - 0.085), 0, z, (math.radians(0), e * math.pi / 2, 0)); collar = lathe("Collar", soften([(R, 0), (0.066, 0), (0.066, 0.022), (R, 0.022)], 0.004), metal, 96); lay(collar, e * (L / 2 - 0.107), 0, z, (0, e * math.pi / 2, 0))
    strip(False)
    if not NIGHT: flags(False, 0.105, L - 0.18)
    take("pipe", L + 0.2, 0.36)
if WHAT == "slug":                                       # what travels along it
    R, z = 0.040, 0.10; side = (0, math.pi / 2, 0); strip(False)
    for n in option("--fill", "memory,disk,network").split(","):
        prof = [(max(R * math.sin(a), 0.0001), -0.045 - R * 0.7 * math.cos(a)) for a in [math.pi / 2 * k / 10 for k in range(11)]] + [(max(R * math.cos(a), 0.0001), 0.045 + R * 0.7 * math.sin(a)) for a in [math.pi / 2 * k / 10 for k in range(11)]]
        o = lay(lathe("Slug", prof, liquid("Slug", dye(hue(n), 1.4), 2 * R, SHINE * 1.2 if NIGHT else 0.02), 96, 80), 0, 0, z, side); take("slug-" + n, 0.26, 0.20); bpy.data.objects.remove(o, do_unlink=True)
if WHAT == "sight":                                      # a gauge glass lying across the picture: how full the drive is
    L, R, z = 1.5, 0.070, 0.10; side = (0, math.pi / 2, 0); real_light(); strip(False, 1.8)
    if not NIGHT: flags(False, 0.125, L)
    for name, l in (("sight-empty", 0.0), ("sight-level", 0.5)):
        made = gauge(l, L, R, hue("disk"), z, False, Matrix(((0, 0, 1), (-1, 0, 0), (0, -1, 0))).to_euler(), 14.0, 0.55, (0.8, 1.0), 0.32)
        for e in (-1, 1): made.append(lay(lathe("End", soften([(R * 0.98, 0.0), (R * 1.14, 0.0), (R * 1.2, 0.012), (R * 1.2, 0.045), (R * 0.9, 0.062), (0.0001, 0.066)], 0.005), metal, 128), e * (L / 2 - 0.03), 0, z, (0, e * math.pi / 2, 0)))
        take(name, L + 0.3, 0.36); [bpy.data.objects.remove(o, do_unlink=True) for o in made]
if WHAT in ("fan", "rotor"):                             # a cooling fan: the ring stays, the blades turn
    if WHAT == "fan":
        lathe("Ring", soften([(0.165, 0.0), (0.200, 0.0), (0.204, 0.012), (0.204, 0.085), (0.194, 0.098), (0.180, 0.098), (0.172, 0.088), (0.170, 0.010)], 0.004), metal, 256); lathe("Well", [(0.171, 0.010), (0.0001, 0.008)], plain("Well", (0.018, 0.022, 0.020), 0.5), 128)
        for k in range(3): b = box("Spoke", 0.085 * math.cos(math.radians(90 + 120 * k)), 0.085 * math.sin(math.radians(90 + 120 * k)), 0.02, 0.18, 0.014, 0.012, plain("Spoke", (0.05, 0.055, 0.05), 0.4, 1.0), 0.003, math.radians(90 + 120 * k))
        take("fan", 0.56, 0.56)
    else:
        for o in list(bpy.data.objects):                 # blades turn, so they are lit evenly from above
            if o.name.startswith(("Pane", "Wall", "Overhead", "Floor", "Lamp", "Far")): o.hide_render = True
        bpy.data.objects["Ceiling"].scale = (30, 30, 1); base.hide_render = True; blade = brass("Blade", turned=False, polish=0.2, worn=0.4); v, f, N, M = [], [], 14, 8
        for q in range(7):
            s0 = len(v)
            for i in range(N + 1):
                r = 0.038 + (0.164 - 0.038) * i / N; sweep = 0.55 * (i / N) ** 1.3; chord = 0.78 - 0.16 * i / N
                for j in range(M + 1): u = j / M - 0.5; a = 2 * math.pi * q / 7 + sweep + u * chord; v.append((r * math.cos(a), r * math.sin(a), 0.055 - u * 0.050 + 0.010 * (1 - (2 * u) ** 2)))
            for i in range(N):
                for j in range(M): a = s0 + i * (M + 1) + j; f.append((a, a + M + 1, a + M + 2, a + 1))
        o = add("Blades", v, f, blade, 60); d = o.modifiers.new("Thick", "SOLIDIFY"); d.thickness = 0.004
        lathe("Hub", soften([(0.045, 0.02), (0.045, 0.078), (0.036, 0.088), (0.014, 0.091), (0.012, 0.086), (0.0001, 0.086)], 0.004), metal, 128); ortho(0.36, 0.36, PX); shoot(os.path.join(OUT, "rotor%s.png" % tag))
print("DONE", WHAT, flush=True)
