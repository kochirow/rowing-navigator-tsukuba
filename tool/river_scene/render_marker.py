"""Render a static navigation marker from a Blender master, bow down."""
from pathlib import Path
import sys

import bpy
from mathutils import Vector

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).parent))
sys.dont_write_bytecode = True
from single_scull import build_scull


def area(location, watts, radius):
    bpy.ops.object.light_add(type="AREA", location=location)
    lamp = bpy.context.object
    lamp.rotation_euler = (-Vector(location)).to_track_quat("-Z", "Y").to_euler()
    lamp.data.shape = "DISK"
    lamp.data.size = radius
    lamp.data.energy = watts


def render(path, build=build_scull, ortho_scale=7.3):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    build()
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.samples = 12
    scene.cycles.use_denoising = True
    scene.render.resolution_x = scene.render.resolution_y = 512
    scene.render.resolution_percentage = 100
    scene.render.film_transparent = True
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGBA"
    scene.view_settings.view_transform = "Standard"
    scene.render.dither_intensity = 0
    # Keep the original alpha coverage while eliminating chroma from denoising.
    graph = bpy.data.node_groups.new("Achromatic marker", "CompositorNodeTree")
    scene.compositing_node_group = graph
    graph.interface.new_socket(name="Image", in_out="OUTPUT", socket_type="NodeSocketColor")
    source = graph.nodes.new("CompositorNodeRLayers")
    mono = graph.nodes.new("CompositorNodeRGBToBW")
    alpha = graph.nodes.new("CompositorNodeSetAlpha")
    output = graph.nodes.new("NodeGroupOutput")
    graph.links.new(source.outputs["Image"], mono.inputs[0])
    graph.links.new(mono.outputs[0], alpha.inputs[0])
    graph.links.new(source.outputs["Alpha"], alpha.inputs[1])
    graph.links.new(alpha.outputs[0], output.inputs[0])
    scene.world = bpy.data.worlds.new("Neutral")
    scene.world.color = (.32, .32, .32)
    # Uniform fill keeps the silhouette legible on the smallest landscape display.
    area((-4, -3, 8), 765, 6)
    area((4, 5, 3), 470, 4)
    bpy.ops.object.camera_add(location=(0, -15, 9.9))
    cam = scene.camera = bpy.context.object
    cam.rotation_euler = (-cam.location).to_track_quat("-Z", "Y").to_euler()
    cam.data.type = "ORTHO"
    cam.data.ortho_scale = ortho_scale
    scene.render.filepath = str(path)
    bpy.ops.render.render(write_still=True)


if __name__ == "__main__":
    render(ROOT / "assets/data/single_scull.png")
