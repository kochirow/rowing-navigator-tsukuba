"""Build the Tsuchiura Bridge scene with Blender. Unit: metre, +Y towards the stern."""
import json
import math
import random
import struct
import sys
from pathlib import Path

import bpy
import bmesh
from mathutils import Vector

DATA = Path(__file__).resolve().parents[2] / "assets" / "data"
ORIGIN = (36.078895313795236, 140.18970910169915)
HEADING = math.radians(292.2168465070967)
NORTH = 111319.49079327358
EAST = NORTH * math.cos(math.radians(ORIGIN[0]))
RANDOM = random.Random(1720)
BATCHES = {}
COLORS = {
    "water": ("234f69", .98), "contact": ("173444", .98),
    "grass": ("99b89a", .92), "slope": ("6a8e88", .95),
    "stone": ("526b7d", .82), "cap": ("b3c4cc", .80),
    "walk": ("c3c9bf", .80), "shadow": ("253e54", .86),
    "pier": ("9caebc", .75), "girder": ("3e5a72", .55),
    "edge": ("b7d0d1", .47), "rail": ("496981", .42),
    "road": ("728187", .83), "wall": ("ccd5da", .9),
    "roof": ("758996", .74), "roof2": ("92a7b5", .82),
    "window": ("879ba0", .42), "bark": ("727b70", .9),
    "leaf": ("719987", .93), "leaf2": ("98b5a0", .92),
    "haze": ("b8c8d4", 1.0),
}


def local(e, n):
    c, s = math.cos(HEADING), math.sin(HEADING)
    return Vector((-c * e + s * n, -s * e - c * n, 0))


def project(p):
    return local((p["lng"] - ORIGIN[1]) * EAST, (p["lat"] - ORIGIN[0]) * NORTH)


def mesh(key, points, faces):
    vertices, polygons = BATCHES.setdefault(key, ([], []))
    start = len(vertices)
    vertices.extend(points)
    polygons.extend(tuple(start + i for i in face) for face in faces)


def box(key, base, size, theta=0):
    u = Vector((math.cos(theta), math.sin(theta), 0)) * (size[0] / 2)
    v = Vector((-math.sin(theta), math.cos(theta), 0)) * (size[1] / 2)
    p = Vector(base)
    pts = [p + d + Vector((0, 0, z)) for z in (0, size[2])
           for d in (-u-v, u-v, u+v, -u+v)]
    mesh(key, pts, [(3, 2, 1, 0), (4, 5, 6, 7)] +
         [(i, (i+1) % 4, (i+1) % 4 + 4, i+4) for i in range(4)])


def capsule(key, base, width, length, axis, height):
    r = width / 2
    v = Vector((-axis.y, axis.x, 0))
    pts = []
    for z in (0, height):
        for side in (1, -1):
            for i in range(9):
                a = math.pi * i / 8
                pts.append(base + side * (axis * (length/2-r+r*math.sin(a))
                                          - v * (r*math.cos(a))) + Vector((0, 0, z)))
    mesh(key, pts, [tuple(reversed(range(18))), tuple(range(18, 36))] +
         [(i, (i+1) % 18, (i+1) % 18 + 18, i+18) for i in range(18)])


def bridge(items, ident):
    deck = next(o for o in items if o["id"] == ident)
    a, b, c, d = map(project, deck["points"][:4])
    u = (b + c - a - d).normalized()
    v = Vector((-u.y, u.x, 0))
    theta = math.atan2(u.y, u.x)
    center = (a + b + c + d) / 4
    # Extend the superstructure over the top of both embankments.
    length = ((b+c-a-d).dot(u) / 2) + 26
    width = abs((d+c-a-b).dot(v) / 2)
    def member(mat, x, y, z, dx, dy, dz):
        box(mat, center + u*x + v*y + Vector((0, 0, z)), (dx,dy,dz), theta)

    member("road", 0, 0, 4.82, length, width, .18)
    member("shadow", 0, 0, 4.72, length, width-.35, .10)
    # Steel plate girders, flanges, transverse stiffeners and pedestrian parapets.
    beams = max(4, round(width / 2.1))
    for i in range(beams):
        y = (width - 1.05) * (i / (beams - 1) - .5)
        member("girder", 0, y, 4.15, length, .20, .57)
        member("edge", 0, y, 4.12, length, .40, .085)
    spans = round(length / 1.8)
    for side in (-1, 1):
        edge = side * width / 2
        member("cap", 0, edge - side*.65, 5, length, 1.3, .13)
        member("pier", 0, edge, 4.74, length, .24, .55)
        for i in range(spans + 1):
            x = length * (i / spans - .5)
            member("rail", x, edge, 5.27, .085, .11, .86)
            member("edge", x, edge - .52*side, 4.17, .085, .31, .55)
        for h in (5.54, 5.81, 6.1):
            member("rail", 0, edge, h, length, .115, .09)
        member("cap", side * (length/2-2.3), 0, 1.5, 4.6, width+.5, 3.51)

    for pier in items:
        if pier.get("bridgeId") != ident or pier["kind"] != "bridgePier":
            continue
        p = list(map(project, pier["points"][:4]))
        ctr = sum(p, Vector()) / 4
        long = (p[1] + p[2] - p[0] - p[3]) / 2
        short = (p[2] + p[3] - p[0] - p[1]) / 2
        if short.length > long.length:
            short, long = long, short
        w, l = short.length, long.length
        for z, mat, extra, h in [(-.12, "shadow", .10, .47),
                                 (.35, "pier", 0, 3.32),
                                 (3.67, "cap", .42, .35),
                                 (4.02, "shadow", .06, .1)]:
            capsule(mat, ctr+Vector((0,0,z)), w+extra, l+extra, long.normalized(), h)


def banks(items):
    for ident, sign in [("shore_north", -1), ("shore_south", 1)]:
        points = sorted([project(p) for p in next(o for o in items if o["id"] == ident)["points"]
                         if -170 < project(p).y < 510], key=lambda p:p.y)
        profile = [(0,-.16,"shadow"),(0,.32,"stone"),(.23,1.25,"cap"),(.34,1.4,"walk"),
                   (3.3,1.4,"grass"),(4,1.44,"slope"),(11,2.6,"grass"),(380,2.6,None)]
        for p, q in zip(points, points[1:]):
            for (x,z,mat),(xx,zz,_) in zip(profile,profile[1:]):
                mesh(mat, [(t.x + offset*sign, t.y, h) for t, offset, h in
                           [(p,x,z),(q,x,z),(q,xx,zz),(p,xx,zz)]], [(0,1,2,3)])
            for j in range(int((q-p).length / 11)):
                t = p.lerp(q, (j+.35)*11/(q-p).length)
                if abs(t.y-55) < 19 or abs(t.y-185)<15 or RANDOM.random()<.32:
                    continue
                pos = t + Vector((sign * RANDOM.uniform(12.5,20), 0, 2.6))
                h = RANDOM.uniform(3.5,6.8)
                box("bark", pos, (.27,.27,h*.6))
                for k in (-1, 0, 1):
                    center = pos + Vector((k*h*.15, k*h*.11, (.72-.13*abs(k))*h))
                    crown(center, h*RANDOM.uniform(.24,.37), "leaf" if k else "leaf2")


def crown(center, size, mat):
    rings = [(-.94,.35),(-.48,.91),(.2,1),(.79,.60),(1,.22)]
    pts = []
    for j,(z,r) in enumerate(rings):
        for i in range(8):
            a = math.pi * (i + .35*j) / 4
            f = size*r*RANDOM.uniform(.85,1.16)
            pts.append(center + Vector((f*math.cos(a),f*math.sin(a),size*z)))
    mesh(mat,pts,[tuple(range(7,-1,-1)),tuple(range(32,40))] +
         [(i, i-i%8+(i+1)%8, i-i%8+(i+1)%8+8, i+8) for i in range(32)])


def houses():
    raw = (DATA / "river_buildings.bin").read_bytes()
    assert raw[:4] == b"RBL1"
    for x,y,l,w,a,_ in struct.iter_unpack("<hhHHHH", raw[8:]):
        p = project(dict(lng=140.2+x/4/(NORTH*math.cos(math.radians(36.08))), lat=36.08+y/4/NORTH))
        if abs(p.x)>305 or p.y < -84 or p.y>370:
            continue
        l, w, a = l/10,w/10,math.radians(a/100)
        u = local(math.cos(a),math.sin(a))
        angle = math.atan2(u.y,u.x)
        v = Vector((-u.y,u.x,0))
        h = 4.8 if l*w<200 else 8 if l*w<800 else 12
        p.z=2.6
        if p.length > 240:
            box("haze",p,(l,w,h),angle)
            continue
        box("wall",p,(l,w,h),angle)
        p.z += h
        if l*w >= 200:
            box("roof2",p,(l+.2,w+.2,.25),angle)
        else:
            s = u*(l/2+.28)
            r = v*(w/2+.25)
            ridge = p + Vector((0,0,1.7))
            mesh(RANDOM.choice(["roof","roof2"]),[p-s-r,p+s-r,p+s+r,p-s+r,ridge-s,ridge+s],
                 [(0,1,5,4),(4,5,2,3),(0,4,3),(1,2,5)])
        if p.length < 175:
            for sign in (-1,1):
                box("window",p+v*(sign*w/2)-Vector((0,0,1.9)),(l*.65,.06,.89),angle)


def river():
    # A uniform, matte river. A narrow footprint separates the white hull
    # from the surface, independent of the solar angle.
    mesh("water", [(-290, -240, 0), (290, -240, 0), (290, 600, 0), (-290, 600, 0)],
         [(0,1,2,3)])
    outline = [(.27 * math.cos(i * math.tau / 64), 4.09 * math.sin(i * math.tau / 64), .005)
               for i in range(64)]
    mesh("contact", outline, [tuple(range(64))])


def materialize():
    for key,(verts,faces) in BATCHES.items():
        color,roughness=COLORS[key]
        rgba=tuple((v/255)**2.2 for v in bytes.fromhex(color))+(1,)
        mat=bpy.data.materials.new(key)
        mat.use_nodes=True
        mat.diffuse_color=rgba
        bs=mat.node_tree.nodes.get("Principled BSDF")
        bs.inputs["Base Color"].default_value=rgba
        bs.inputs["Roughness"].default_value=max(.78,roughness)
        data=bpy.data.meshes.new(key)
        data.from_pydata(verts,[],faces)
        if key in ("water", "contact"):
            for poly in data.polygons:
                poly.use_smooth=True
        else:
            bm=bmesh.new()
            bm.from_mesh(data)
            bmesh.ops.recalc_face_normals(bm,faces=bm.faces[:])
            bm.to_mesh(data)
            bm.free()
        data.materials.append(mat)
        obj=bpy.data.objects.new(key,data)
        bpy.context.collection.objects.link(obj)


def build_world():
    BATCHES.clear()
    RANDOM.seed(1720)
    config=json.loads((DATA/"sakuragawa_obstacles.json").read_text(encoding="utf-8"))
    items=config["dangerZoneBaselines"]+config["obstacles"]
    for name in ("bridge_tsuchiura","bridge_zenigame"):
        bridge(items,name)
    banks(items)
    houses()
    river()
    materialize()


if __name__ == "__main__":
    bpy.ops.wm.read_factory_settings(use_empty=True)
    build_world()
    output=Path(sys.argv[sys.argv.index("--")+1]).resolve()
    bpy.ops.export_scene.gltf(filepath=str(output), export_format="GLB",export_yup=True,export_apply=True)
