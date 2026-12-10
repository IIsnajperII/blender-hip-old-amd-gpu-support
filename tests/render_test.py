# Headless check: render the default cube on the HIP GPU, as a solid and as a volume.
# Run through test.sh, which compares the volume render against the CPU.
import sys
import bpy

args = sys.argv[sys.argv.index("--") + 1:]
device, material, out = args[0], args[1], args[2]

prefs = bpy.context.preferences.addons["cycles"].preferences
prefs.compute_device_type = "HIP"
prefs.get_devices()
hip = [d for d in prefs.devices if d.type == "HIP"]
for d in prefs.devices:
    d.use = d.type == "HIP"
print("HIP_DEVICES:", ", ".join(d.name for d in hip) or "none", flush=True)
if device == "GPU" and not hip:
    sys.exit(2)

scene = bpy.context.scene
scene.render.engine = "CYCLES"
scene.cycles.device = device
scene.cycles.samples = 64
scene.cycles.use_denoising = False
scene.cycles.seed = 0
scene.render.resolution_x, scene.render.resolution_y = 320, 240
scene.render.image_settings.file_format = "PNG"

if material == "volume":
    mat = bpy.data.materials.new("TestVolume")
    mat.use_nodes = True
    nodes, links = mat.node_tree.nodes, mat.node_tree.links
    output = nodes["Material Output"]
    for link in list(output.inputs["Surface"].links):
        links.remove(link)
    links.new(nodes.new("ShaderNodeVolumePrincipled").outputs[0], output.inputs["Volume"])
    bpy.data.objects["Cube"].data.materials[0] = mat

scene.render.filepath = out
bpy.ops.render.render(write_still=True)
print("RENDER_OK", flush=True)
