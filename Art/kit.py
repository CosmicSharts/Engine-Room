"""Shared pieces for the pictures the app is assembled from: scene, light, camera, metals, enamel, glass.
Everything is modelled here and path-traced with Blender's Cycles; no photographs and no downloads."""
import bpy, math, os, sys
import numpy as np
from mathutils import Vector

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
def option(name, default=None):
    return ARGS[ARGS.index(name) + 1] if name in ARGS else default
HERE = os.path.dirname(os.path.abspath(__file__))

def start(samples=128, look="AgX - Medium High Contrast", exposure=0.0):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    s = bpy.context.scene; s.render.engine = "CYCLES"; c = s.cycles
    if option("--gpu"):
        p = bpy.context.preferences.addons["cycles"].preferences; p.compute_device_type = "METAL"; p.get_devices()
        for d in p.devices: d.use = d.type == "METAL"
        c.device = "GPU"
    else: c.device = "CPU"; s.render.threads_mode = "FIXED"; s.render.threads = int(option("--threads", 6))
    c.samples = int(option("--samples", samples)); c.use_adaptive_sampling = True; c.adaptive_threshold = float(option("--noise", 0.012)); c.adaptive_min_samples = 24; c.filter_width = float(option("--soft", 1.5))
    c.use_denoising = True; c.denoiser = "OPENIMAGEDENOISE"; c.denoising_input_passes = "RGB_ALBEDO_NORMAL"; c.denoising_prefilter = "ACCURATE"
    c.max_bounces = 12; c.glossy_bounces = 8; c.diffuse_bounces = 4; c.transmission_bounces = 12; c.transparent_max_bounces = 16; c.caustics_reflective = False; c.caustics_refractive = False; c.sample_clamp_indirect = 8
    s.render.film_transparent = True; s.view_settings.view_transform = "AgX"; s.view_settings.look = look; s.view_settings.exposure = exposure
    i = s.render.image_settings; i.file_format = "PNG"; i.color_mode = "RGBA"; i.color_depth = "16"; i.compression = 40
    return s

def camera(w, h, px, cx=0.0, cy=0.0, roll=0.0, distance=9.0):
    """Looks straight down at the panel through a long lens. w and h are the size of the picture at the panel."""
    s = bpy.context.scene; o = s.camera
    if o is None: o = bpy.data.objects.new("Camera", bpy.data.cameras.new("Camera")); bpy.context.collection.objects.link(o); s.camera = o
    d = o.data; d.sensor_fit = "HORIZONTAL"; d.sensor_width = 36; d.lens = 36 * distance / w; d.shift_x = cx / w; d.shift_y = cy / w; d.clip_end = 100
    o.location = (0, 0, distance); o.rotation_euler = (0, 0, roll); s.render.resolution_x = round(w * px); s.render.resolution_y = round(h * px); s.render.resolution_percentage = 100
    return o

def shoot(path): bpy.context.scene.render.filepath = path; bpy.ops.render.render(write_still=True); print("SAVED", path, flush=True)

# --- shapes

def add(name, verts, faces, mat=None, smooth=40):
    m = bpy.data.meshes.new(name); m.from_pydata(verts, [], faces); m.update(); o = bpy.data.objects.new(name, m); bpy.context.collection.objects.link(o)
    if smooth: m.polygons.foreach_set("use_smooth", [True] * len(m.polygons)); m.set_sharp_from_angle(angle=math.radians(smooth))
    if mat: m.materials.append(mat)
    return o

def soften(profile, radius, steps=5):
    """Rounds every corner of a profile, as a lathe tool and years of polish would."""
    out = [profile[0]]
    for i in range(1, len(profile) - 1):
        a, b, c = (Vector(p) for p in profile[i - 1:i + 2]); u, v = a - b, c - b; r = min(radius, u.length * 0.45, v.length * 0.45)
        if r < 1e-6: out.append(tuple(b)); continue
        p, q = b + u.normalized() * r, b + v.normalized() * r
        for k in range(steps + 1): t = k / steps; out.append(tuple((1 - t) ** 2 * p + 2 * t * (1 - t) * b + t ** 2 * q))
    return out + [profile[-1]]

def lathe(name, profile, mat=None, turns=360, smooth=40, center=(0, 0, 0)):
    v, f, n = [], [], len(profile)
    for k in range(turns):
        a = 2 * math.pi * k / turns; ca, sa = math.cos(a), math.sin(a); v += [(r * ca + center[0], r * sa + center[1], z + center[2]) for r, z in profile]
    for k in range(turns):
        j = (k + 1) % turns
        for i in range(n - 1): f.append((k * n + i, j * n + i, j * n + i + 1, k * n + i + 1))
    o = add(name, v, f, mat, smooth); return o

def box(name, x, y, z, sx, sy, sz, mat=None, bevel=0.0, turn=0.0):
    v = [(i * sx / 2, j * sy / 2, k * sz / 2) for i in (-1, 1) for j in (-1, 1) for k in (-1, 1)]
    o = add(name, v, [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)], mat, 0); o.location = (x, y, z); o.rotation_euler = (0, 0, turn)
    if bevel: b = o.modifiers.new("Bevel", "BEVEL"); b.width = bevel; b.segments = 4; b.limit_method = "NONE"
    return o

def cut(o, tool):
    b = o.modifiers.new("Cut", "BOOLEAN"); b.operation = "DIFFERENCE"; b.object = tool; b.solver = "EXACT"
    bpy.context.view_layer.objects.active = o; o.select_set(True); bpy.ops.object.modifier_apply(modifier=b.name); o.select_set(False); bpy.data.objects.remove(tool, do_unlink=True); return o

# --- materials

class Mat:
    def __init__(s, name):
        s.m = bpy.data.materials.new(name); s.m.use_nodes = True; s.t = s.m.node_tree; s.t.nodes.clear(); s.out = s.node("ShaderNodeOutputMaterial"); s.b = s.node("ShaderNodeBsdfPrincipled"); s.link(s.b, 0, s.out, 0)
    def node(s, kind, **k):
        n = s.t.nodes.new(kind)
        for a, v in k.items(): setattr(n, a, v)
        return n
    def link(s, a, i, b, j): s.t.links.new(a.outputs[i], b.inputs[j]); return b
    def set(s, n=None, **k):
        for a, v in k.items(): (n or s.b).inputs[a.replace("_", " ")].default_value = v
        return n or s.b
    def coords(s, scale=(1, 1, 1), offset=(0, 0, 0), kind="Object"):
        c = s.node("ShaderNodeTexCoord"); m = s.node("ShaderNodeMapping"); m.inputs["Scale"].default_value = scale; m.inputs["Location"].default_value = offset; s.link(c, kind, m, 0); return m
    def noise(s, at, scale, detail=3.0, rough=0.5, dims="3D"):
        n = s.node("ShaderNodeTexNoise", noise_dimensions=dims); n.inputs["Scale"].default_value = scale; n.inputs["Detail"].default_value = detail; n.inputs["Roughness"].default_value = rough
        if at: s.link(at, 0, n, "W" if dims == "1D" else "Vector")
        return n
    def math(s, op, a, b=None, clamp=False):
        n = s.node("ShaderNodeMath", operation=op, use_clamp=clamp)
        for i, x in enumerate((a, b)):
            if x is None: continue
            if isinstance(x, (int, float)): n.inputs[i].default_value = x
            else: s.link(x[0], x[1], n, i) if isinstance(x, tuple) else s.link(x, 0, n, i)
        return n
    def range(s, x, a, b, c, d): n = s.node("ShaderNodeMapRange"); s.link(x, 0, n, 0); [setattr(n.inputs[i + 1], "default_value", v) for i, v in enumerate((a, b, c, d))]; return n
    def mix(s, fac, a, b, blend="MIX"):
        n = s.node("ShaderNodeMix", data_type="RGBA", blend_type=blend)
        for i, x in ((0, fac), (6, a), (7, b)):
            if isinstance(x, (int, float, tuple)): n.inputs[i].default_value = x if i == 0 or len(x) == 4 else (*x, 1)
            else: s.t.links.new(x.outputs[2 if x.bl_idname == "ShaderNodeMix" else 0], n.inputs[i])
        return n
    def bump(s, x, distance, strength=1.0, after=None):
        n = s.node("ShaderNodeBump"); n.inputs["Strength"].default_value = strength; n.inputs["Distance"].default_value = distance; s.link(x, 0, n, "Height")
        if after: s.link(after, 0, n, "Normal")
        return n

def crevice(m, distance): a = m.node("ShaderNodeAmbientOcclusion", samples=8); a.inputs["Distance"].default_value = distance; return m.range(m.math("SUBTRACT", 1.0, (a, 1)), 0.25, 0.95, 0.0, 1.0)

def brass(name="Brass", turned=True, dark=0.0, polish=0.15, worn=1.0, spin=0.6):
    """Lacquer long gone: bright where hands and rags reach, brown in the corners, fine tool marks everywhere."""
    m = Mat(name); at = m.coords(); smudge = m.noise(at, 2.7, 6, 0.6); m.set(Metallic=1.0, Specular_Tint=(1, 0.93, 0.78, 1))
    spots = m.range(m.noise(at, 60, 4, 0.7), 0.60, 0.72, 0.0, 0.35 * worn); tone = m.mix(m.range(smudge, 0.35, 0.7, 0.0, 1.0), (0.86, 0.585, 0.215), (0.74, 0.465, 0.145))
    tone = m.mix(spots, tone, (0.30, 0.155, 0.045)); tone = m.mix(m.range(crevice(m, 0.045), 0, 1, dark, 0.85), tone, (0.085, 0.045, 0.016)); m.t.links.new(tone.outputs[2], m.b.inputs["Base Color"])
    r = m.math("ADD", m.range(smudge, 0.3, 0.75, polish, polish + 0.16), m.math("MULTIPLY", spots, 0.6)); m.link(r, 0, m.b, "Roughness")
    if turned:
        c = m.node("ShaderNodeTexCoord"); xy = m.node("ShaderNodeSeparateXYZ"); m.link(c, "Object", xy, 0); rad = m.math("SQRT", m.math("ADD", m.math("MULTIPLY", (xy, 0), (xy, 0)), m.math("MULTIPLY", (xy, 1), (xy, 1))))
        lines = m.noise(m.math("MULTIPLY", rad, 1.0), 260, 5, 0.75, "1D"); m.link(m.bump(m.noise(at, 5, 3), 0.0010, 1.0, m.bump(lines, 0.00034)), 0, m.b, "Normal")
        t = m.node("ShaderNodeTangent", direction_type="RADIAL", axis="Z"); m.link(t, 0, m.b, "Tangent"); m.set(Anisotropic=spin)
    else:
        grain = m.noise(m.coords((160, 5, 40)), 1.0, 4, 0.7); m.link(m.bump(m.noise(at, 7, 3), 0.0007, 1.0, m.bump(grain, 0.00025)), 0, m.b, "Normal")
    return m.m

def plain(name, color, rough=0.5, metal=0.0, coat=0.0):
    m = Mat(name); m.set(Base_Color=(*color, 1), Roughness=rough, Metallic=metal, Coat_Weight=coat); return m.m

def glow(name, color, strength, inner=None):
    m = bpy.data.materials.new(name); m.use_nodes = True; t = m.node_tree; t.nodes.clear(); o = t.nodes.new("ShaderNodeOutputMaterial"); e = t.nodes.new("ShaderNodeEmission"); e.inputs[0].default_value = (*color, 1); e.inputs[1].default_value = strength; t.links.new(e.outputs[0], o.inputs[0])
    if inner is not None:                                    # softer towards the edges, like cloth over a lamp
        c = t.nodes.new("ShaderNodeTexCoord"); g = t.nodes.new("ShaderNodeTexGradient"); g.gradient_type = "SPHERICAL"; k = t.nodes.new("ShaderNodeMapping"); k.inputs["Scale"].default_value = (2, 2, 2); r = t.nodes.new("ShaderNodeMapRange"); r.interpolation_type = "SMOOTHSTEP"; r.inputs[3].default_value = strength * inner; r.inputs[4].default_value = strength; t.links.new(c.outputs["Object"], k.inputs[0]); t.links.new(k.outputs[0], g.inputs[0]); t.links.new(g.outputs[1], r.inputs[0]); t.links.new(r.outputs[0], e.inputs[1])
    return m

# --- light

def card(name, at, size, color, strength, inner=None, aim=(0, 0, 0)):
    w, h = size; o = add(name, [(-0.5, -0.5, 0), (0.5, -0.5, 0), (0.5, 0.5, 0), (-0.5, 0.5, 0)], [(0, 1, 2, 3)], glow(name, color, strength, inner), 0); o.scale = (w, h, 1); o.location = at
    o.rotation_euler = (Vector(aim) - Vector(at)).to_track_quat("-Z", "Y").to_euler(); o.visible_camera = False; o.visible_shadow = False; return o

def rig(night=False):
    """The engine room's own light. By day a skylight of six panes up to the left and a pale wall to the right; at night one warm lamp and the glow of the dials."""
    w = bpy.data.worlds.new("Room"); bpy.context.scene.world = w; w.use_nodes = True; b = w.node_tree.nodes.get("Background") or w.node_tree.nodes.new("ShaderNodeBackground"); b.inputs[0].default_value = (0.70, 0.80, 0.76, 1) if not night else (0.10, 0.17, 0.20, 1); b.inputs[1].default_value = 0.16 if not night else 0.05
    c = Vector((-3.1, 3.9, 4.6)); f = (-c).to_track_quat("-Z", "Y"); k = 1.0 if not night else 0.075
    for i in (-1, 0, 1):
        for j in (-0.5, 0.5): p = c + f @ Vector((i * 1.12, j * 1.55, 0)); o = card("Pane", p, (1.0, 1.42), (1.0, 0.97, 0.90) if not night else (0.5, 0.7, 1.0), 19 * k); o.rotation_euler = f.to_euler()
    card("Wall", (5.2, 0.6, 3.0), (2.6, 6.0), (0.86, 0.95, 0.90), 2.6 * k, 0.1); card("Overhead", (0.3, 5.6, 1.5), (7.5, 0.55), (1, 0.98, 0.93), 9 * k); card("Floor", (0, -5.2, 2.2), (7, 1.6), (0.95, 0.80, 0.62), 0.9 * k, 0.3)
    card("Ceiling", (-1.7, 2.2, 13), (13, 13), (0.92, 1.0, 0.97), 0.95 * k, 0.0)
    if night: card("Lamp", (-1.5, 4.4, 3.2), (3.0, 1.0), (1.0, 0.72, 0.42), 11, 0.3); card("Far", (4.6, -1.0, 3.0), (1.4, 5.0), (0.45, 0.85, 0.85), 1.5, 0.2); card("Glow", (-1.0, 1.6, 12.5), (10, 10), (1.0, 0.80, 0.58), 0.34, 0.0)

def paint(name, color, rough=0.32, chips=0.0):
    """Stove enamel on metal: a smooth coat with the faint ripple of a sprayed surface."""
    m = Mat(name); at = m.coords(); m.set(Base_Color=(*color, 1), Roughness=rough, Coat_Weight=0.8, Coat_Roughness=0.06); n = m.bump(m.noise(at, 26, 2), 0.0006); m.link(n, 0, m.b, "Normal"); m.link(n, 0, m.b, "Coat Normal"); return m.m

def linear(h):
    """A hex colour as Blender wants it."""
    return tuple(((v / 12.92) if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4) for v in ((h >> 16 & 255) / 255, (h >> 8 & 255) / 255, (h & 255) / 255))

# --- for the smaller parts, which are pictured square on so that they can be stretched and set side by side

def ortho(w, h, px, cx=0.0, cy=0.0):
    s = bpy.context.scene; o = s.camera
    if o is None: o = bpy.data.objects.new("Camera", bpy.data.cameras.new("Camera")); bpy.context.collection.objects.link(o); s.camera = o
    d = o.data; d.type = "ORTHO"; d.sensor_fit = "HORIZONTAL"; d.ortho_scale = w; d.clip_end = 100; o.location = (cx, cy, 9); o.rotation_euler = (0, 0, 0)
    s.render.resolution_x = round(w * px); s.render.resolution_y = round(h * px); s.render.resolution_percentage = 100; return o

def see_through(m, dim=0.94):
    """Lets light through to whatever is behind, so that glass does not stand in its own shadow."""
    p = m.node("ShaderNodeLightPath"); t = m.node("ShaderNodeBsdfTransparent"); t.inputs[0].default_value = (dim, dim, dim, 1); x = m.node("ShaderNodeMixShader"); m.link(p, "Is Shadow Ray", x, 0); m.link(m.b, 0, x, 1); m.link(t, 0, x, 2); m.link(x, 0, m.out, 0); return m

def clear(name="Glass", ior=1.5, tint=(0.985, 1.0, 0.992), dim=0.95, rough=0.0):
    m = Mat(name); m.set(Base_Color=(*tint, 1), Roughness=rough, IOR=ior, Transmission_Weight=1.0); return see_through(m, dim).m

def liquid(name, through, depth, shine=0.0, axis=2):
    """Coloured by what it swallows: `through` is the light left after `depth` of it. Against glass it bends light the other way than against air.
    shine: how brightly it glows of itself where it is `depth` deep. The glow comes from all through it, so thin edges stay dark and the shape shows."""
    m = Mat(name); sigma = [-math.log(max(v, 0.002)) / depth for v in through]; top = max(sigma) * 1.02 + 1e-6
    m.set(Base_Color=(1, 1, 1, 1), Roughness=0.0, Transmission_Weight=1.0); c = m.node("ShaderNodeTexCoord"); xyz = m.node("ShaderNodeSeparateXYZ"); m.link(c, "Normal", xyz, 0)
    m.link(m.range(m.math("ABSOLUTE", (xyz, axis)), 0.5, 0.7, 1.36 / 1.5, 1.36), 0, m.b, "IOR"); see_through(m, 1.0)
    v = m.node("ShaderNodeVolumeAbsorption"); v.inputs["Color"].default_value = (*[1 - x / top for x in sigma], 1); v.inputs["Density"].default_value = top
    if shine:
        e = m.node("ShaderNodeEmission"); q = max(through); e.inputs[0].default_value = (*[x / q for x in through], 1); e.inputs[1].default_value = shine / depth; a = m.node("ShaderNodeAddShader"); m.link(v, 0, a, 0); m.link(e, 0, a, 1); v = a
    m.link(v, 0, m.out, "Volume"); return m.m

def flags(upright, half, length, height=0.30, color=(0.012, 0.016, 0.014)):
    """What a photographer does to draw the edges of glass on a pale ground: black boards just out of the picture, seen by nothing but the glass."""
    made = []
    for s in (-1, 1):
        a, b = length / 2, s * half; v = [(b, -a, 0.0), (b, a, 0.0), (b, a, height), (b, -a, height)] if upright else [(-a, b, 0.0), (a, b, 0.0), (a, b, height), (-a, b, height)]
        o = add("Flag", v, [(0, 1, 2, 3)], plain("Black", color, 0.9), 0); o.visible_camera = False; o.visible_diffuse = False; o.visible_shadow = False; made.append(o)
    return made

def ground(color, rough=0.45):
    """The wall or plate behind. Every part is pictured on two of these; the difference tells how much of it can be seen through."""
    o = add("Ground", [(-8, -8, 0), (8, -8, 0), (8, 8, 0), (-8, 8, 0)], [(0, 1, 2, 3)], plain("Ground", color, rough), 0); return o

def slab(name, w, h, z0, z1, radius, mat, bevel=0.012, steps=12):
    """A plate with rounded corners and softened edges."""
    pts = []
    for cx, cy, a0 in ((w / 2 - radius, h / 2 - radius, 0), (-w / 2 + radius, h / 2 - radius, 90), (-w / 2 + radius, -h / 2 + radius, 180), (w / 2 - radius, -h / 2 + radius, 270)):
        for k in range(steps + 1): a = math.radians(a0 + 90 * k / steps); pts.append((cx + radius * math.cos(a), cy + radius * math.sin(a)))
    n = len(pts); o = add(name, [(x, y, z0) for x, y in pts] + [(x, y, z1) for x, y in pts], [tuple(range(n - 1, -1, -1)), tuple(range(n, 2 * n))] + [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)], mat, 30)
    if bevel: b = o.modifiers.new("Bevel", "BEVEL"); b.width = bevel; b.segments = 5; b.limit_method = "ANGLE"; b.angle_limit = math.radians(50)
    return o

def screw(x, y, z, r, turn, mat, dark):
    seat = lathe("Seat", [(r * 1.16, z), (r * 1.1, z + r * 0.03), (r * 1.02, z - r * 0.15)], dark, 40, 30, (x, y, 0))
    s = lathe("Screw", soften([(0.0001, z + r * 0.52), (r * 0.55, z + r * 0.48), (r * 0.9, z + r * 0.26), (r, z + r * 0.02), (r, z - r * 0.3)], r * 0.08, 3), mat, 64, 40); cut(s, box("Tool", 0, 0, z + r * 0.52, r * 2.8, r * 0.27, r * 0.62)); s.location = (x, y, 0); s.rotation_euler = (0, 0, turn); return [seat, s]
