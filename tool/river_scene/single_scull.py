"""Competition single, in metres. Bow -Y, rower faces +Y, Z up."""
from math import cos, pi, sin, tau
from pathlib import Path
import sys

import bpy
from mathutils import Vector

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.dont_write_bytecode = True
from rower import build_rower

FINISH = {}


def finish(name, value, roughness):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    tint = (value, value, value, 1)
    mat.diffuse_color = tint
    bs = mat.node_tree.nodes["Principled BSDF"]
    bs.inputs["Base Color"].default_value = tint
    bs.inputs["Roughness"].default_value = roughness
    FINISH[name] = mat


def loft(name, rings, mat, caps=True):
    n = len(rings[0])
    verts = [p for row in rings for p in row]
    faces = [(i+j, i+(j+1)%n, i+n+(j+1)%n, i+n+j)
             for i in range(0, len(verts)-n, n) for j in range(n)]
    if caps:
        faces.extend([tuple(reversed(range(n))), tuple(range(len(verts)-n, len(verts)))])
    data = bpy.data.meshes.new(name)
    data.from_pydata(verts, [], faces)
    data.materials.append(FINISH[mat])
    for face in data.polygons:
        face.use_smooth = len(face.vertices) == 4
    obj = bpy.data.objects.new(name, data)
    bpy.context.collection.objects.link(obj)
    return obj


def tube(name, a, b, r1, r2, mat="rigger", rounded=False):
    a, b = Vector(a), Vector(b)
    axis = (b-a).normalized()
    u = axis.orthogonal().normalized()
    v = axis.cross(u)
    path = [(a, r1), (b, r2)]
    if rounded:
        angles = (pi/8, pi/4, 3*pi/8, 1.56)
        path = ([(a-axis*r1*sin(t), r1*cos(t)) for t in reversed(angles)]
                + path + [(b+axis*r2*sin(t), r2*cos(t)) for t in angles])
    loft(name, [[p + u*(r*cos(i*tau/12)) + v*(r*sin(i*tau/12))
                 for i in range(12)] for p,r in path], mat)


def oval(name, center, radii, mat="figure"):
    a,b,c = radii
    rings = []
    for j in range(13):
        t = 1.569*(2*j/12-1)
        rings.append([Vector(center)+Vector((a*cos(t)*cos(i*tau/16),
                                              b*cos(t)*sin(i*tau/16),c*sin(t)))
                      for i in range(16)])
    loft(name, rings, mat)


def limb(name, start, end, r1, r2):
    tube(name, start, end, r1, r2, "figure", True)


def shell():
    # Deck camber and curved bottom share a continuous longitudinal profile.
    sections = []
    for j in range(85):
        t = -1 + 2*j/84
        f = max(.012, 1-abs(t)**1.73)
        width = .164*f*(1-.07*t)
        gunwale = .132+.038*t*t
        ring = []
        for i in range(24):
            a = i*tau/24
            bottom = .08 + .164*f
            deck = .026 if abs(t)>.27 else .011
            ring.append((width*cos(a),t*4.08,gunwale - sin(a)*(bottom if i<12 else deck)))
        sections.append(ring)
    loft("Shell", sections, "lacquer")
    oval("Bow ball", (0,-4.08,.18), (.035,)*3, "lacquer")
    oval("Cockpit", (0,.06,.151), (.154,1.00,.019), "recess")
    oval("Slide seat", (0,-.36,.207), (.151,.14,.031), "seat")
    for side, s in (("Port",-1),("Starboard",1)):
        x = s*.073
        tube(side+" slide", (x,-.60,.174), (x,.25,.17), .012,.012)
        tube(side+" footplate", (x,.50,.126), (x,.602,.248), .039,.046,"seat")
    rim = []
    for j in range(41):
        a = tau*j/40
        rim.append([(.154*cos(a)+.012*cos(a)*cos(i*tau/8),
                     .06+.99*sin(a)+.012*sin(a)*cos(i*tau/8),
                     .166+.012*sin(i*tau/8)) for i in range(8)])
    loft("Coaming", rim, "lacquer", False)


def scull(name, s):
    # The inboard handle crosses the centreline. Its height at the overlap
    # differs by 52 mm, so the two grips clear each other.
    hand = Vector((-s*.084,-.23,.598 if s == 1 else .65))
    pin = Vector((s*.797,.157,.403 if s == 1 else .435))
    axis = (pin-hand).normalized()
    # Tapered wing, backstay, oarlock and collar.
    tube(name+" wing", (s*.104,.48,.17), pin-Vector((0,0,.072)), .047,.026)
    tube(name+" stay", (s*.132,-.29,.16), pin-Vector((0,0,.061)), .017,.016)
    tube(name+" pin", pin-Vector((0,0,.102)), pin+Vector((0,0,.042)), .018,.018)
    oval(name+" gate", pin, (.048,.047,.042), "seat")
    tube(name+" grip", hand-axis*.095, hand+axis*.087, .023,.022,"seat")
    tube(name+" collar", pin-axis*.077, pin-axis*.033, .041,.041,"seat")
    tube(name+" shaft", hand+axis*.08, hand+axis*2.32,.025,.018,"lacquer")
    blade = []
    across = Vector((-axis.y,axis.x,0)).normalized()
    for length,w in [(2.20,.014),(2.30,.05),(2.42,.102),(2.73,.122),(2.78,.106)]:
        p = hand + axis*length
        p.z = max(.043, p.z)
        blade.append([p+across*(w*cos(i*tau/12))
                      + Vector((0,0,.011*sin(i*tau/12)-.18*w*cos(i*tau/12)*s))
                      for i in range(12)])
    loft(name+" blade", blade,"lacquer")


def build_scull():
    for params in [("lacquer",1,.29),("seat",.72,.70),("rigger",.86,.43),
                   ("figure",.93,.79),("recess",.67,.86)]:
        finish(*params)
    shell()
    scull("Port", -1)
    scull("Starboard", 1)
    build_rower(oval, limb)


if __name__ == "__main__":
    bpy.ops.wm.read_factory_settings(use_empty=True)
    build_scull()
    output = HERE / "preview/assets/single_scull.glb"
    bpy.ops.export_scene.gltf(filepath=str(output), export_format="GLB",
                              export_yup=True, export_apply=True)
