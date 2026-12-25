"""A mechanical counter: enamelled number drums side by side behind a brass window. One unit is 100 points, the wall lies at z = 0.
First the brass frame, then the drums the app puts together: 0 to 9, a blank one, and the narrow plates with a point, a colon and nothing.
blender -b -P counter.py -- --out <folder> [--night 1] [--px 400]"""
import os, sys; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from kit import *

NIGHT = option("--night") == "1"; OUT = option("--out"); PX = float(option("--px", 400)); tag = "-night" if NIGHT else ""
os.makedirs(OUT, exist_ok=True); start(exposure=0.45 if not NIGHT else 1.05); rig(NIGHT)
PALE, DARK = ((0.80, 0.84, 0.80), (0.16, 0.17, 0.165)) if not NIGHT else ((0.17, 0.20, 0.19), (0.018, 0.030, 0.025))
H, CELL, SLIM, R, TOP = 0.36, 0.24, 0.09, 0.27, -0.028
base = ground(PALE); fine = brass("Fine", turned=False, polish=0.12, worn=0.3)

def outline(w, h, r, steps=10):
    p = []
    for cx, cy, a0 in ((w / 2 - r, h / 2 - r, 0), (-w / 2 + r, h / 2 - r, 90), (-w / 2 + r, -h / 2 + r, 180), (w / 2 - r, -h / 2 + r, 270)):
        for k in range(steps + 1): a = math.radians(a0 + 90 * k / steps); p.append((cx + r * math.cos(a), cy + r * math.sin(a), math.cos(a), math.sin(a)))
    return p
def surround(name, w, h, r, profile, mat):
    p, n = outline(w, h, r), len(profile); v = [(x + nx * a, y + ny * a, z) for x, y, nx, ny in p for a, z in profile]; m = len(p)
    return add(name, v, [(i * n + j, i * n + j + 1, (i + 1) % m * n + j + 1, (i + 1) % m * n + j) for i in range(m) for j in range(n - 1)], mat, 38)

if "frame" in option("--what", "frame,drums"):
    W = 1.8; f = surround("Frame", W, H, 0.022, soften([(0.0, 0.002), (0.0, 0.026), (0.006, 0.036), (0.018, 0.036), (0.023, 0.027), (0.031, 0.027), (0.036, 0.014), (0.036, 0.0)], 0.0035, 6), fine)
    s = box("Dark", 0, 0, 0.001, W + 0.01, H + 0.01, 0.002, plain("Dark", (0.006, 0.009, 0.008), 0.5))
    for k, c in enumerate((PALE, DARK)):
        base.data.materials.clear(); base.data.materials.append(plain("Ground%d" % k, c, 0.45)); ortho(W + 0.24, H + 0.24, PX); shoot(os.path.join(OUT, "frame%s-%d.png" % (tag, k)))
        f.hide_render = s.hide_render = True; ortho(W + 0.24, H + 0.24, 40); shoot(os.path.join(OUT, "frame%s-g%d.png" % (tag, k))); f.hide_render = s.hide_render = False
    for o in (f, s): bpy.data.objects.remove(o, do_unlink=True)

if "drums" in option("--what", "frame,drums"):
    base.location.z = -2; enamel = paint("Drum", (0.010, 0.020, 0.016), 0.24); cream = paint("Cream", (0.80, 0.76, 0.62), 0.34);
    if NIGHT:                                            # painted with something that keeps a little light, as on a ship's instruments
        e = next(n for n in cream.node_tree.nodes if n.type == "BSDF_PRINCIPLED"); e.inputs["Emission Color"].default_value = (1.0, 0.90, 0.66, 1); e.inputs["Emission Strength"].default_value = 0.20
    steel = plain("Shaft", (0.10, 0.10, 0.10), 0.4, 1.0)
    face = bpy.data.fonts.load("/System/Library/Fonts/Supplemental/DIN Alternate Bold.ttf")
    def drum(x, w, r=R, name="Drum", mat=enamel, b=0.006):
        o = lathe(name, soften([(0.0001, -w / 2), (r - 0.0, -w / 2), (r, w / 2), (0.0001, w / 2)], b, 5), mat, 480, 50); o.rotation_euler = (0, math.pi / 2, 0); o.location = (x, 0, TOP - R); return o
    def letter(ch, x):
        c = bpy.data.curves.new("Letter", "FONT"); c.body = ch; c.font = face; c.size = 0.335; c.align_x = "CENTER"; c.align_y = "CENTER"; c.extrude = 0.2; c.resolution_u = 16
        t = bpy.data.objects.new("Letter", c); bpy.context.collection.objects.link(t); t.location = (x, 0, TOP); bpy.context.view_layer.update()
        m = bpy.data.meshes.new_from_object(t.evaluated_get(bpy.context.evaluated_depsgraph_get())); bpy.data.objects.remove(t, do_unlink=True); ys = [v.co.y for v in m.vertices]; xs = [v.co.x for v in m.vertices]
        for v in m.vertices: v.co.y -= (min(ys) + max(ys)) / 2; v.co.x -= (min(xs) + max(xs)) / 2
        o = bpy.data.objects.new("Letter", m); bpy.context.collection.objects.link(o); o.location = (x, 0, TOP); m.materials.clear(); m.materials.append(cream); tool = drum(x, CELL * 1.2, R + 0.0016, "Tool", cream, 0.0005)
        b = o.modifiers.new("On", "BOOLEAN"); b.operation = "INTERSECT"; b.object = tool; b.solver = "EXACT"; bpy.context.view_layer.objects.active = o; o.select_set(True); bpy.ops.object.modifier_apply(modifier=b.name); o.select_set(False); bpy.data.objects.remove(tool, do_unlink=True)
        o.data.polygons.foreach_set("use_smooth", [True] * len(o.data.polygons)); o.data.set_sharp_from_angle(angle=math.radians(40)); return o
    # Each is pictured at the same spot, between two blank neighbours, so that the light falls on all of them alike in whatever order they come to stand
    for y in (-1, 1): box("Edge", 0, y * (H / 2 + 0.25), -0.10, 4, 0.5, 0.27, fine, 0.004)
    box("Back", 0, 0, -0.75, 4, 1.5, 0.05, plain("Dark", (0.004, 0.005, 0.005), 0.6))
    def plate(x): return box("Plate", x, 0, TOP - 0.022, SLIM - 0.006, H * 1.4, 0.02, enamel, 0.004)
    beside = [drum(i * (CELL + k * CELL), CELL - 0.010) for i in (-1, 1) for k in range(3)]; own = drum(0, CELL - 0.010)
    for k, ch in enumerate("0123456789 "):
        made = [letter(ch, 0)] if ch != " " else []; ortho(CELL, H, PX); shoot(os.path.join(OUT, "drum-%d%s.png" % (k, tag))); [bpy.data.objects.remove(o, do_unlink=True) for o in made]
    bpy.data.objects.remove(own, do_unlink=True); plate(0)
    for o in beside: o.location.x -= math.copysign((CELL - SLIM) / 2, o.location.x)
    for k, dots in enumerate(((-0.095,), (-0.062, 0.062), ())):
        made = [lathe("Dot", soften([(0.0001, 0.004), (0.017, 0.004), (0.017, 0.0)], 0.002, 4), cream, 96, 40, (0, y, TOP - 0.012)) for y in dots]; ortho(SLIM, H, PX); shoot(os.path.join(OUT, "slim-%d%s.png" % (k, tag))); [bpy.data.objects.remove(o, do_unlink=True) for o in made]
