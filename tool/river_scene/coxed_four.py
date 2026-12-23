"""Bow-coxed sweep four, 13.4 m. Bow -Y, rowers face +Y, water at Z = 0."""
from math import cos, pi, sin, tau
from pathlib import Path
import sys

import bpy
from mathutils import Vector

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.dont_write_bytecode = True
from render_marker import render
from rower import build_rower
from single_scull import finish, limb, loft, oval, tube


def shell():
    # The deck drops between the gunwales to form the cockpit sole.
    sections = []
    for j in range(161):
        t = j / 80 - 1
        y = .0175 + 6.6825*t
        f = max(.012, 1 - abs(t)**2.55)
        w = .245*f
        rail = .165 + .037*t*t
        depth = min(1, max(0, (y + 4.43)*6), max(0, (3.70 - y)*6))
        ring = [(w*cos(i*pi/16), y, rail - (.095 + .22*f)*sin(i*pi/16))
                for i in range(17)]
        for x, drop in [(-.98, 0), (-.88, 0), (-.79, .092), (0, .108),
                        (.79, .092), (.88, 0), (.98, 0)]:
            ring.append((x*w, y, rail + .015 + .015*(1-abs(x)) - depth*drop))
        sections.append(ring)
    loft("Shell", sections, "lacquer")
    oval("Bow ball", (0, -6.665, .21), (.035,)*3, "lacquer")
    # Aft skeg, rudder and stock.
    loft("Skeg", [[(w*cos(i*tau/16), y + r*sin(i*tau/16), z) for i in range(16)]
                  for y, r, z, w in [(5.24, .065, -.165, .005),
                                     (5.18, .120, -.13, .009),
                                     (5.09, .174, .035, .011)]], "rigger")
    tube("Rudder stock", (0, 5.35, -.123), (0, 5.35, .045), .007, .007)
    oval("Rudder", (0, 5.408, -.076), (.009, .084, .081), "seat")


def station(number, y, side):
    """Both hand positions, the sleeve and the blade share a single sweep axis."""
    name = f"Seat {number} "
    origin = Vector((0, y, 0))
    butt = Vector((-.245*side, -.266, .65))
    lock = Vector((.86*side, .143, .455))
    axis = (lock - butt).normalized()
    across = Vector((-axis.y, axis.x, 0)).normalized()
    up = Vector((0, 0, 1))

    def at(point):
        return origin + Vector(point)

    def body(part, center, radii):
        oval(name + part, at(center), radii)

    def segment(part, a, b, r1, r2):
        limb(name + part, at(a), at(b), r1, r2)

    def sweep_arm(oval, limb, tag, s, shoulder):
        inside = s == side
        hand = butt + axis*(.385 if inside else .081)
        elbow = Vector((s*.305, -.423 if inside else -.516, .535))
        wrist = elbow + (hand - elbow)*.77
        limb("UpperArm_" + tag, shoulder, elbow, .051, .038)
        oval("Elbow_" + tag, elbow, (.038,)*3)
        limb("Forearm_" + tag, elbow, wrist, .041, .025)
        limb("Palm_" + tag, wrist, hand + .016*up, .025, .032)
        forward = side*across
        for i in range(4):
            p = hand + axis*((i-1.5)*.020)
            limb(f"Finger{i+1}_" + tag, p + .025*up, p + .026*forward - .01*up, .011, .009)
        limb("Thumb_" + tag, hand - .022*forward, hand - s*side*.043*axis - .024*up, .014, .011)

    oval(name+"Recess", at((0, .02, .105)), (.158, .66, .019), "recess")
    oval(name+"Slide seat", at((0, -.36, .194)), (.151, .14, .033), "seat")
    for offset in (-.53, .22):
        tube(name+"Crosspiece", at((-.154, offset, .118)), at((.154, offset, .118)),
             .029, .029, "seat")
    for s in (-1, 1):
        x = s*.081
        tube(name+"Rail", at((x, -.61, .155)), at((x, .27, .15)), .013, .013)
        tube(name+"Footplate", at((x, .49, .12)), at((x, .605, .239)), .042, .047, "seat")
    build_rower(body, segment, sweep_arm)
    pin = at(lock)
    for part, offset, drop, root, tip in [("Wing", .49, .073, .047, .026),
                                          ("Stay", -.31, .066, .021, .017)]:
        mount = at((side*.172, offset, .175))
        tube(name+part+" bracket", mount - .094*up, mount, .034, .027, "seat")
        tube(name+part, mount, pin - drop*up, root, tip)
    tube(name+"Pin", pin - .104*up, pin + .048*up, .019, .019)
    oval(name+"Gate", pin, (.052, .051, .044), "seat")
    handle = at(butt)
    tube(name+"Grip", handle, handle + .452*axis, .025, .024, "seat")
    tube(name+"Collar", pin - .084*axis, pin - .042*axis, .045, .045, "seat")
    tube(name+"Shaft", handle + .44*axis, handle + 3.18*axis, .029, .020, "lacquer")
    # The feathered blades are slightly cupped, with a swept leading edge.
    blade = []
    for length, width, offset in [(3.09, .018, 0), (3.18, .068, .018),
                                  (3.31, .117, .036), (3.68, .139, .05),
                                  (3.76, .123, .054)]:
        center = handle + length*axis + side*offset*across
        ring = []
        for i in range(16):
            a = i*tau/16
            h = .012*sin(a) + width*(.12*cos(a)**2 - side*.23*cos(a))
            ring.append(center + width*cos(a)*across + h*up)
        blade.append(ring)
    loft(name+"Blade", blade, "lacquer")


def bow_cox():
    # Reclined, facing the bow, with hands on the steering lines.
    oval("Cox well", (0, -3.52, .104), (.159, .78, .028), "recess")
    tube("Backrest", (0, -3.27, .125), (0, -2.93, .407), .092, .093, "seat")
    oval("Cox pelvis", (0, -3.31, .204), (.137, .118, .092))
    limb("Cox abdomen", (0, -3.26, .248), (0, -3.118, .38), .102, .109)
    oval("Cox ribcage", (0, -3.067, .447), (.146, .109, .135))
    limb("Cox neck", (0, -3.032, .52), (0, -2.986, .645), .056, .048)
    oval("Cox cranium", (0, -3.00, .704), (.073, .091, .103))
    oval("Cox jaw", (0, -3.042, .648), (.053, .061, .056))
    oval("Cox nose", (0, -3.093, .685), (.011, .017, .02))
    oval("Cox visor", (0, -3.092, .751), (.075, .068, .009), "seat")
    for s in (-1, 1):
        shoulder = (s*.155, -3.049, .484)
        elbow = (s*.175, -3.191, .27)
        hand = (s*.125, -3.451, .272)
        oval("Cox earpiece", (s*.073, -2.999, .698), (.016, .027, .033), "seat")
        limb("Cox shoulder", (s*.035, -3.034, .515), shoulder, .065, .055)
        limb("Cox upper arm", shoulder, elbow, .047, .034)
        limb("Cox forearm", elbow, hand, .038, .022)
        oval("Cox hand", hand, (.029, .045, .031))
        eye = (s*.168, -3.80, .181)
        oval("Fairlead", eye, (.018, .025, .015), "seat")
        tube("Steering line", hand, eye, .006, .005, "seat")
        knee = (s*.080, -3.68, .239)
        ankle = (s*.077, -4.066, .144)
        limb("Cox thigh", (s*.068, -3.33, .211), knee, .071, .047)
        limb("Cox shank", knee, ankle, .045, .029)
        limb("Cox shoe", ankle, (s*.081, -4.168, .243), .033, .026)


def build_four():
    for params in [("lacquer", 1, .29), ("seat", .72, .70), ("rigger", .86, .43),
                   ("figure", .93, .79), ("recess", .67, .86)]:
        finish(*params)
    shell()
    bow_cox()
    for number, side in enumerate((-1, 1, -1, 1), 1):
        station(number, (number - 2)*1.4, side)


if __name__ == "__main__":
    bpy.ops.wm.read_factory_settings(use_empty=True)
    build_four()
    bpy.ops.export_scene.gltf(filepath=str(HERE / "preview/assets/coxed_four.glb"),
                              export_format="GLB", export_yup=True, export_apply=True)
    render(HERE.parents[1] / "assets/data/coxed_four.png", build_four, 9.95)
