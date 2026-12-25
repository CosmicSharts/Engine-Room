"""The engine order telegraph. Dial radius 1, panel at z = -0.12.
blender -b -P telegraph.py -- --maps <folder with the dial maps> --out <folder> --what beauty|base|hand|glass|marks|icon [--night 1] [--px 320] [--load-angle -20]"""
import os, sys; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from kit import *
from kit import screw as bolt

NIGHT = option("--night") == "1"; MAPS = option("--maps"); OUT = option("--out"); WHAT = option("--what", "beauty"); PX = float(option("--px", 320)); SWEEP = 130
os.makedirs(OUT, exist_ok=True); s = start(exposure=0.45 if not NIGHT else 1.05); rig(NIGHT)

def picture(m, name, data=True):
    n = m.node("ShaderNodeTexImage", interpolation="Cubic", extension="EXTEND"); n.image = bpy.data.images.load(os.path.join(MAPS, name)); n.image.colorspace_settings.name = "Non-Color" if data else "sRGB"
    m.link(m.coords((1 / 1.8, 1 / 1.8, 1), (0.5, 0.5, 0)), 0, n, 0); return n

def enamel():
    m = Mat("Enamel"); at = m.coords(); c = picture(m, "dial-colour.png", False); vary = m.range(m.noise(at, 2.2, 5, 0.6), 0.3, 0.7, 0.95, 1.05)
    tone = m.mix(1.0, c, vary, "MULTIPLY"); dust = crevice(m, 0.07); tone = m.mix(m.range(dust, 0, 1, 0, 0.55), tone, (0.012, 0.022, 0.018)); m.t.links.new(tone.outputs[2], m.b.inputs["Base Color"])
    peel = m.noise(at, 9, 2, 0.5); rise = m.bump(picture(m, "dial-height.png"), 0.0065); m.link(m.bump(peel, 0.0011, 1.0, rise), 0, m.b, "Normal"); m.link(m.bump(peel, 0.0011, 1.0, rise), 0, m.b, "Coat Normal")
    m.link(m.range(m.noise(at, 5, 6, 0.65), 0.3, 0.75, 0.26, 0.42), 0, m.b, "Roughness"); m.set(Coat_Weight=1.0, Coat_Roughness=0.035, Specular_IOR_Level=0.4)
    if NIGHT:
        lit = m.mix(picture(m, "dial-red.png"), (1.0, 0.78, 0.47), (1.0, 0.085, 0.012)); m.t.links.new(lit.outputs[2], m.b.inputs["Emission Color"])
        m.link(m.math("ADD", m.math("MULTIPLY", picture(m, "dial-letters.png"), 0.40), m.math("MULTIPLY", picture(m, "dial-red.png"), 0.36)), 0, m.b, "Emission Strength")
    return m.m

metal = brass(polish=0.17, spin=0.82); hand_metal = brass("Hand", turned=False, polish=0.09, worn=0.12); hub_metal = brass("Hub", polish=0.10, worn=0.3)
parts = {"base": [], "hand": [], "glass": []}

# Body and bezel, turned in one piece: a flange for the screws, a raised bead, then a slope down to the enamel.
rim = soften([(0.985, -0.12), (1.0, -0.105), (1.0, 0.035), (0.985, 0.05), (0.932, 0.054), (0.927, 0.046), (0.921, 0.054), (0.914, 0.098), (0.895, 0.112), (0.874, 0.104), (0.868, 0.060), (0.858, 0.012), (0.852, -0.01)], 0.006)
parts["base"].append(lathe("Bezel", rim, metal, 512))
parts["base"].append(lathe("Dial", [(0.0001, 0.010), (0.25, 0.0094), (0.5, 0.0072), (0.7, 0.004), (0.82, 0.001), (0.862, -0.002)], enamel(), 256, 60))
dark = plain("Slot", (0.02, 0.014, 0.008), 0.6)
for k in range(8):
    a = math.radians(22.5 + 45 * k); x, y = 0.959 * math.cos(a), 0.959 * math.sin(a); seat = lathe("Seat", [(0.0215, 0.053), (0.0205, 0.0535), (0.019, 0.050)], dark, 40, 30, (x, y, 0))
    screw = lathe("Screw", soften([(0.0001, 0.0625), (0.010, 0.0618), (0.0165, 0.058), (0.0185, 0.0535), (0.0185, 0.046)], 0.0015, 3), brass("Screw%d" % k, turned=False, dark=0.06), 48, 40)
    slot = box("Tool", 0, 0, 0.0625, 0.05, 0.0048, 0.012); cut(screw, slot); screw.location = (x, y, 0); screw.rotation_euler = (0, 0, [0.3, 1.9, 1.1, 2.6, 0.8, 2.2, 1.5, 0.1][k]); parts["base"] += [seat, screw]

# The pointer: a bevelled brass frame filled with ivory lume, like the hand of a good watch, so that it reads at every angle and after dark.
def pointer():
    out = [(-0.285, 0.030), (-0.262, 0.044), (-0.12, 0.056), (0.10, 0.058), (0.592, 0.0425), (0.606, 0.0425), (0.618, 0.086), (0.836, 0.0022)]; lo, edge, v, f = 0.052, 0.070, [], []; flat = 0.60
    def wide(y):
        for (a, u), (b, w) in zip(out, out[1:]):
            if a <= y <= b: return u + (w - u) * (y - a) / (b - a)
    def top(w): return edge + 0.42 * w * (1 - flat) + 0.003
    for y, w in out: v += [(-w, y, lo), (-w, y, edge), (-w * flat, y, top(w)), (w * flat, y, top(w)), (w, y, edge), (w, y, lo)]
    n = 6
    for i in range(len(out) - 1):
        a, b = i * n, i * n + n
        for k in range(n - 1): f.append((a + k, a + k + 1, b + k + 1, b + k))
        f.append((a + n - 1, a, b, b + n - 1))
    f.append(tuple(range(n - 1, -1, -1))); e = (len(out) - 1) * n; f.append(tuple(range(e, e + n))); o = add("Pointer", v, f, hand_metal, 0)
    b = o.modifiers.new("Bevel", "BEVEL"); b.width = 0.0026; b.segments = 3; b.limit_method = "ANGLE"; b.angle_limit = math.radians(12)
    m = Mat("Lume"); at = m.coords(); tone = m.mix(m.range(m.noise(at, 40, 4, 0.7), 0.35, 0.7, 0, 1), (0.93, 0.87, 0.72), (0.82, 0.74, 0.57)); m.t.links.new(tone.outputs[2], m.b.inputs["Base Color"]); m.set(Roughness=0.42, Coat_Weight=0.35, Coat_Roughness=0.2, Emission_Color=(1.0, 0.90, 0.70, 1) if not NIGHT else (1.0, 0.76, 0.43, 1), Emission_Strength=0.16 if not NIGHT else 0.62); m.link(m.bump(m.noise(at, 90, 3), 0.0007), 0, m.b, "Normal"); made = [o]
    for a, b, k in ((0.176, 0.578, 0.80), (0.636, 0.800, 0.80)):                                        # one bar along the shaft, one wedge in the head
        ys = [a + (b - a) * q / 12 for q in range(13)]; half = [wide(y) * flat * k for y in ys]; z = [top(wide(y)) for y in ys]; vv = [(-h, y, q - 0.004) for y, h, q in zip(ys, half, z)] + [(h, y, q - 0.004) for y, h, q in zip(ys, half, z)] + [(-h, y, q + 0.0035) for y, h, q in zip(ys, half, z)] + [(h, y, q + 0.0035) for y, h, q in zip(ys, half, z)]; c = 13; ff = []
        for i in range(12): ff += [(2 * c + i, 3 * c + i, 3 * c + i + 1, 2 * c + i + 1), (i, 2 * c + i, 2 * c + i + 1, i + 1), (c + i, c + i + 1, 3 * c + i + 1, 3 * c + i)]
        ff += [(0, c, 3 * c, 2 * c), (12, 2 * c + 12, 3 * c + 12, c + 12)]; l = add("Lume", vv, ff, m.m, 0); q = l.modifiers.new("Bevel", "BEVEL"); q.width = 0.0028; q.segments = 3; q.limit_method = "ANGLE"; made.append(l)
    return made
parts["hand"] += pointer()
boss = lathe("Boss", soften([(0.150, 0.02), (0.158, 0.060), (0.158, 0.098), (0.146, 0.112), (0.112, 0.114), (0.106, 0.106), (0.100, 0.114), (0.094, 0.138), (0.070, 0.150), (0.0001, 0.156)], 0.0045), hub_metal, 256); parts["hand"].append(boss)
cap = lathe("Cap", soften([(0.0001, 0.176), (0.022, 0.174), (0.036, 0.166), (0.040, 0.156), (0.040, 0.140)], 0.003), brass("Cap", turned=False, dark=0.03), 96); cut(cap, box("Tool", 0, 0, 0.176, 0.1, 0.0095, 0.022, None, 0, math.radians(38))); parts["hand"].append(cap)

# Domed glass, seated in the bead.
R, sag, rise0 = 0.872, 0.105, 0.088; C = (R * R + sag * sag) / (2 * sag); dome = [(max(R * k / 40, 0.0001), rise0 + sag - C + math.sqrt(C * C - (R * k / 40) ** 2)) for k in range(41)]
clear = Mat("Glass"); clear.set(Base_Color=(1, 1, 1, 1), Roughness=0.0, IOR=1.5, Transmission_Weight=1.0); glass = lathe("Glass", dome, None, 256, 60); parts["glass"].append(glass)
def film(black):
    """Thin glass: only what it reflects, over whatever is behind it. A little soft, as a reflection is never in focus when the dial is."""
    m = bpy.data.materials.new("Film"); m.use_nodes = True; t = m.node_tree; t.nodes.clear(); o = t.nodes.new("ShaderNodeOutputMaterial"); x = t.nodes.new("ShaderNodeMixShader"); f = t.nodes.new("ShaderNodeFresnel"); f.inputs[0].default_value = 1.5
    g = t.nodes.new("ShaderNodeBsdfGlossy"); g.inputs["Roughness"].default_value = float(option("--soft", 0.13)); b = t.nodes.new("ShaderNodeBsdfTransparent" if not black else "ShaderNodeEmission")
    if black: b.inputs[1].default_value = 0
    t.links.new(f.outputs[0], x.inputs[0]); t.links.new(b.outputs[0], x.inputs[1]); t.links.new(g.outputs[0], x.inputs[2]); t.links.new(x.outputs[0], o.inputs[0]); return m

panel = add("Panel", [(-6, -6, -0.12), (6, -6, -0.12), (6, 6, -0.12), (-6, 6, -0.12)], [(0, 1, 2, 3)], plain("Paint", (0.55, 0.62, 0.57) if not NIGHT else (0.05, 0.075, 0.07), 0.5), 0); panel.is_shadow_catcher = True
def aim(deg):
    for o in parts["hand"]: o.rotation_euler = (0, 0, -math.radians(deg))
def only(*names):
    for n, l in parts.items():
        for o in l: o.hide_render = n not in names
tag = "-night" if NIGHT else ""
def path(n): return os.path.join(OUT, n + tag + ".png")

if WHAT == "beauty":
    if option("--panel"): panel.is_shadow_catcher = False
    glass.data.materials.append(film(False)); aim(float(option("--angle", 62))); camera(2.3, 2.3, PX); shoot(path("beauty"))
if WHAT == "icon":                                       # the instrument bolted to a cast plate, in the shape macOS gives its icons
    only("base"); panel.hide_render = True; H, n = 1.1705, 5.0; pts = []
    for k in range(360): a = 2 * math.pi * (k + 0.5) / 360; ca, sa = math.cos(a), math.sin(a); pts.append((H * math.copysign(abs(ca) ** (2 / n), ca), H * math.copysign(abs(sa) ** (2 / n), sa)))
    def outline(k, z): return [(x * k, y * k, z) for x, y in pts]
    m = Mat("Cast"); at = m.coords(); worn = m.noise(at, 3.1, 6, 0.6); tone = m.mix(m.range(worn, 0.35, 0.7, 0, 1), (0.020, 0.044, 0.036), (0.030, 0.062, 0.050)); tone = m.mix(m.range(crevice(m, 0.10), 0, 1, 0, 0.7), tone, (0.004, 0.009, 0.007)); m.t.links.new(tone.outputs[2], m.b.inputs["Base Color"])
    sand = m.bump(m.noise(at, 34, 3, 0.55), 0.0055, 0.9, m.bump(m.noise(at, 5, 2), 0.004)); m.link(sand, 0, m.b, "Normal"); m.link(sand, 0, m.b, "Coat Normal"); m.set(Coat_Weight=1.0, Coat_Roughness=0.13, Specular_IOR_Level=0.5); m.link(m.range(worn, 0.3, 0.75, 0.30, 0.46), 0, m.b, "Roughness")
    rings = [(0.965, -0.42), (0.995, -0.40), (1.0, -0.36)] + [(1.0 - 0.040 * (1 - math.cos(math.radians(q))), -0.215 + 0.045 * math.sin(math.radians(q))) for q in range(0, 91, 10)] + [(0.930, -0.172), (0.922, -0.180), (0.914, -0.186), (0.905, -0.180), (0.897, -0.172)]      # a rounded edge, then a groove all the way round
    v, f = [], []
    for k, z in rings: v += outline(k, z)
    for i in range(len(rings) - 1): f += [(i * 360 + k, i * 360 + (k + 1) % 360, (i + 1) * 360 + (k + 1) % 360, (i + 1) * 360 + k) for k in range(360)]
    f.append(tuple((len(rings) - 1) * 360 + k for k in range(360))); add("Plate", v, f, m.m, 50)
    lathe("Foot", soften([(1.052, -0.172), (1.052, -0.135), (1.030, -0.118), (0.98, -0.118)], 0.008), brass("Foot", polish=0.2, spin=0.7), 384)
    for i, (x, y) in enumerate(((-1, 1), (1, 1), (1, -1), (-1, -1))): bolt(x * 0.868, y * 0.868, -0.165, 0.088, [0.55, 2.0, 1.2, 2.75][i], brass("Bolt", turned=False, polish=0.12), dark)
    camera(1024 / 352, 1024 / 352, PX); shoot(path("icon" + option("--as", "")))
if WHAT == "base":
    only("base"); camera(2.4, 2.4, PX); shoot(path("base"))
if WHAT == "hand":
    # The camera turns with the pointer, so every picture shows it upright and lit from where the light really is.
    only("base", "hand"); panel.hide_render = True
    for o in parts["base"]:
        if o.name.startswith("Dial"): o.is_shadow_catcher = True
        else: o.visible_camera = False
    n = int(option("--frames", 49)); ks = [int(k) for k in option("--only").split(",")] if option("--only") else range(n)
    for k in ks:
        d = -SWEEP + 2 * SWEEP * k / (n - 1); aim(d); camera(0.62, 1.44, PX, 0, 0.26, -math.radians(d)); shoot(path("hand-%02d" % k))
if WHAT == "glass":
    only("glass"); glass.data.materials.append(film(True)); panel.is_shadow_catcher = False; black = bpy.data.materials.new("Black"); black.use_nodes = True; t = black.node_tree; t.nodes.clear(); o = t.nodes.new("ShaderNodeOutputMaterial"); e = t.nodes.new("ShaderNodeEmission"); e.inputs[1].default_value = 0; t.links.new(e.outputs[0], o.inputs[0])
    panel.data.materials.clear(); panel.data.materials.append(black)
    bpy.data.objects["Overhead"].hide_render = True; bpy.data.objects["Ceiling"].hide_render = True
    for o in bpy.data.objects:
        if o.name.startswith("Pane"): o.scale *= 1.02
    camera(2.0, 2.0, PX); shoot(path("glass"))
if WHAT == "marks":
    # Riders that sit on the bezel, one for each part of the Mac, as pilots set bugs on a dial: a brass tray filled with enamel.
    only("base"); panel.hide_render = True
    matt = plain("Matt", (0.5, 0.4, 0.2), 0.9)                # polished brass would speckle the shadows it catches
    for o in parts["base"]: o.is_shadow_catcher = True; o.hide_render = not o.name.startswith("Bezel"); o.data.materials.clear(); o.data.materials.append(matt)
    def wedge(name, tip, back, half, z0, z1, mat, bevel, round_tip=0.007, round_back=0.016):
        out = []; pts = [(0, tip, round_tip), (half, back, round_back), (-half, back, round_back)]
        for i, (x, y, r) in enumerate(pts):
            b = Vector((x, y)); u = (Vector(pts[i - 1][:2]) - b).normalized(); w = (Vector(pts[(i + 1) % 3][:2]) - b).normalized()
            for k in range(9): q = k / 8; out.append(tuple((1 - q) ** 2 * (b + u * r) + 2 * q * (1 - q) * b + q ** 2 * (b + w * r)))
        n = len(out); o = add(name, [(x, y, z0) for x, y in out] + [(x, y, z1) for x, y in out], [tuple(range(n - 1, -1, -1)), tuple(range(n, 2 * n))] + [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)], mat, 35)
        b = o.modifiers.new("Bevel", "BEVEL"); b.width = bevel; b.segments = 5; b.limit_method = "ANGLE"; b.angle_limit = math.radians(50); return o
    tray = wedge("Tray", 0.868, 1.056, 0.068, 0.108, 0.140, brass("TrayBrass", turned=False, polish=0.10, worn=0.2), 0.004); rider = wedge("Rider", 0.886, 1.047, 0.0565, 0.12, 0.147, None, 0.010, 0.005, 0.012)
    f = int(option("--frames", 9))
    for name, day, night in (("cpu", 0xDE3206, 0xFF4E1C), ("gpu", 0x6229A8, 0x9058F0), ("memory", 0x0F69C0, 0x2E84E6)):
        c = linear(night if NIGHT else day); rider.data.materials.clear(); p = paint("Rider " + name, c, 0.25)
        if NIGHT: q = p.node_tree.nodes["Principled BSDF"]; q.inputs["Emission Color"].default_value = (*c, 1); q.inputs["Emission Strength"].default_value = 0.30
        rider.data.materials.append(p)
        for k in ([int(x) for x in option("--only").split(",")] if option("--only") else range(f)):
            d = -SWEEP + 2 * SWEEP * k / (f - 1); a = -math.radians(d); rider.rotation_euler = (0, 0, a); tray.rotation_euler = (0, 0, a); camera(0.30, 0.36, PX, 0, 0.99, a); shoot(path("mark-%s-%d" % (name, k)))
