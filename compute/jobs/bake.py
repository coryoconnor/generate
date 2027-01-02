import bpy
from meshes import only


def node(tree, kind):
    return next(each for each in tree.nodes if each.type == kind)


def bake(full, low, size, pixels, metal, reach, cage=None):
    scene = bpy.context.scene
    scene.render.engine, scene.cycles.device, scene.cycles.samples = "CYCLES", "CPU", 8 if cage else 4
    settings = scene.render.bake
    settings.use_selected_to_active, settings.use_cage, settings.margin = True, bool(cage), 12 if cage else 8
    if cage:
        settings.cage_object, settings.cage_extrusion, settings.max_ray_distance = cage[0], 0, cage[1]
    else:
        settings.cage_extrusion, settings.max_ray_distance = reach * size, reach * 2.5 * size
    source, material = full.active_material.node_tree, bpy.data.materials.new(low.name)
    material.use_nodes = True
    tree = material.node_tree
    low.data.materials.clear()
    low.data.materials.append(material)
    only(low)
    full.select_set(True)
    shader, surface = node(source, "BSDF_PRINCIPLED"), node(source, "OUTPUT_MATERIAL").inputs["Surface"]
    original, glow = surface.links[0].from_socket, source.nodes.new("ShaderNodeEmission")

    def picture(name, space, kind):
        image = bpy.data.images.new(name, pixels, pixels, alpha=False)
        image.colorspace_settings.name = space
        made = tree.nodes.new("ShaderNodeTexImage")
        made.image = image
        for other in tree.nodes:
            other.select = False
        made.select, tree.nodes.active = True, made
        bpy.ops.object.bake(type=kind)
        image.pack()
        return made.outputs["Color"]

    target = node(tree, "BSDF_PRINCIPLED")
    for name, space in (("Base Color", "sRGB"), ("Roughness", "Non-Color"), ("Metallic", "Non-Color")):
        value, colour = shader.inputs[name], glow.inputs["Color"]
        for link in list(colour.links):
            source.links.remove(link)
        if name == "Metallic" and not metal:
            colour.default_value = (0, 0, 0, 1)
        elif value.links:
            source.links.new(value.links[0].from_socket, colour)
        else:
            flat = value.default_value
            colour.default_value = flat if name == "Base Color" else (flat, flat, flat, 1)
        source.links.new(glow.outputs["Emission"], surface)
        tree.links.new(picture(name, space, "EMIT"), target.inputs[name])
    source.links.new(original, surface)
    scene.cycles.samples = 4 if cage else 1
    bend = tree.nodes.new("ShaderNodeNormalMap")
    tree.links.new(picture("Normal", "Non-Color", "NORMAL"), bend.inputs["Color"])
    tree.links.new(bend.outputs["Normal"], target.inputs["Normal"])
