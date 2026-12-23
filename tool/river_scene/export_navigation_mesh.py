"""Bake the 1x and 4+ Blender masters into indexed, metre-scale RIV1 meshes.

blender -b --factory-startup --python-exit-code 1 -P tool/river_scene/export_navigation_mesh.py
"""
from math import isfinite
from pathlib import Path
from struct import Struct
import sys

import bpy
from mathutils import Vector

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.dont_write_bytecode = True
from single_scull import build_scull
from coxed_four import build_four


OUTPUT = HERE.parents[1] / "assets/data"
TONE = {"lacquer": 255, "figure": 237, "rigger": 218, "seat": 187, "recess": 170}
HEADER = Struct("<4sII")
VERTEX = Struct("<fffBBBB")
FACE = Struct("<HHH")


def samples(name, rows, cols, four):
    """Subsample each loft independently to retain long, thin blades and shafts."""
    if name == "Shell":
        # Keep both gunwales and the cockpit edges where the deck steps down.
        if four:
            return (sorted({*range(0, rows, 8), 26, 27, 28, 122, 123, 124}),
                    [0, 1, 3, 6, 8, 10, 13, 15, 16, 18, 20, 22])
        return range(0, rows, 4), range(0, cols, 2)
    if rows == 13:  # Ellipsoids. More detail for heads and upper bodies.
        if not four or any(part in name.lower() for part in ("cranium", "ribcage", "bow ball")):
            return [0, 2, 4, 6, 8, 10, 12], range(0, cols, 2)
        return [0, 3, 6, 9, 12], [0, 3, 5, 8, 11, 13]
    if rows == 10:  # Keep the rounded ends of each limb.
        return [0, 2, 4, 5, 7, 9], range(0, cols, 2)
    return range(rows), range(0, cols, 2)


def axes(v):
    # Blender (+X right, +Z up, -Y bow) to Y-up, +Z-forward GLB coordinates.
    return Vector((v.x, v.z, -v.y))


def component(obj, four):
    # Each capped loft in single_scull.py ends with its last cross-section.
    mesh = obj.data
    cols = len(mesh.polygons[-1].vertices)
    rows, remainder = divmod(len(mesh.vertices), cols)
    assert not remainder and cols >= 3, obj.name
    longitudinal, around = samples(obj.name, rows, cols, four)
    assert longitudinal[0] == 0 and longitudinal[-1] == rows - 1
    points, normals, faces, rings = [], [], [], []
    for row in longitudinal:
        ring = []
        pole = rows in (10, 13) and row in (0, rows - 1)
        if pole:
            # Collapse the tiny cap of an ellipsoid or rounded limb to its pole.
            section = mesh.vertices[row * cols:(row + 1) * cols]
            ring.append(len(points))
            points.append(axes(sum((v.co for v in section), Vector()) / cols))
            normals.append(axes(sum((v.normal for v in section), Vector())).normalized())
        else:
            for col in around:
                v = mesh.vertices[row * cols + col]
                ring.append(len(points))
                points.append(axes(v.co))
                normals.append(axes(v.normal).normalized())
        rings.append(ring)

    for a, b in zip(rings, rings[1:]):
        for i in range(len(around)):
            if len(a) > 1:
                faces.append((a[i-1], a[i], b[i % len(b)]))
            if len(b) > 1:
                faces.append((a[(i-1) % len(a)], b[i], b[i-1]))
    for cap in ([rings[0][0], *rings[0][:0:-1]], rings[-1]):
        if obj.name.lower().endswith("blade"):
            # Join the upper and lower contours along the blade's curved edge.
            for i in range(len(cap) // 2):
                if i > 0:
                    faces.append((cap[i], cap[-i-1], cap[-i]))
                if i + 1 < len(cap) // 2:
                    faces.append((cap[i], cap[i+1], cap[-i-1]))
        else:
            for i in range(2, len(cap)):
                faces.append((cap[0], cap[i-1], cap[i]))

    base = points[0]
    volume6 = sum((points[i]-base).dot((points[j]-base).cross(points[k]-base))
                  for i, j, k in faces)
    assert abs(volume6) > 1e-11, obj.name
    if volume6 < 0:
        faces = [(i, k, j) for i, j, k in faces]
        normals = [-n for n in normals]
    assert all(n.length > .99 for n in normals), obj.name
    for i, j, k in faces:
        face = (points[j] - points[i]).cross(points[k] - points[i])
        assert face.dot(normals[i] + normals[j] + normals[k]) > 0, obj.name
    return points, normals, faces


def export(name, build, four):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    build()
    vertices, triangles = [], []
    for obj in sorted(bpy.context.scene.objects, key=lambda item: item.name):
        # Small fittings that are below a pixel at the navigation distance.
        if any(item in obj.name.lower() for item in (
            "finger", "thumb", "ear", "nose", "coaming", "trapezius",
            "pectoral", "lat_", "glute", "heel", "fairlead",
            "steering line", "ankle", "calf", "bracket",
        )):
            continue
        points, normals, faces = component(obj, four)
        tone = TONE[obj.data.materials[0].name]
        offset = len(vertices)
        for p, n in zip(points, normals):
            assert all(isfinite(x) for x in p)
            vertices.append(VERTEX.pack(*p, tone, *(round(127*x + 128) for x in n)))
        triangles.extend(FACE.pack(offset+i, offset+j, offset+k) for i, j, k in faces)
    assert len(vertices) < 65536
    result = HEADER.pack(b"RIV1", len(vertices), len(triangles)) + b"".join(vertices + triangles)
    (OUTPUT / (name + ".mesh")).write_bytes(result)
    print(name, len(vertices), "vertices", len(triangles), "triangles", len(result), "bytes")


if __name__ == "__main__":
    export("single_scull", build_scull, False)
    export("coxed_four", build_four, True)
