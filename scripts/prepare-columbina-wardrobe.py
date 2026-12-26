"""Prepare local Phase 07 and 08 assets with Blender's background Python runner.

The two studies share a calibrated skeleton. Reuse the verified USD skeleton
and default pose after checking the Blender rig, without exporting test actions.
"""

from collections import defaultdict
import hashlib
import json
from math import pi
from pathlib import Path
import shutil
import tempfile

import bpy
from mathutils import Matrix
import numpy as np
from pxr import Gf, Sdf, Usd, UsdGeom, UsdShade, UsdSkel, Vt


ROOT = Path(__file__).resolve().parents[1]
STUDIES = ROOT / "LocalAssets/Columbina"
OUTPUT = ROOT / "Bina/Resources/Characters"
PARTS = ("Base.Clean", "Head.Face", "Head.Hair", "Head.Trim",
         "Pajamas.Top", "Pajamas.Bottom", "Pajamas.Details")
SLEEVES = {
    "Sleeve Lower.L": "Body_Release_Lower_L",
    "Sleeve Lower.R": "Body_Release_Lower_R",
    "Sleeve Raise.L": "Body_Lift_L",
    "Sleeve Raise.R": "Body_Lift_R",
}


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def array(items, field, width=3, dtype=np.float32):
    result = np.empty((len(items), width), dtype)
    items.foreach_get(field, result.ravel())
    return result


def copy_rig(stage, reference):
    rig = bpy.data.objects["Columbina.Rig"]
    source = Usd.Stage.Open(str(reference))
    skeleton = UsdSkel.Skeleton.Get(source, "/Columbina/Refined/Skeleton")
    names = list(skeleton.GetJointNamesAttr().Get())
    if names != [b.name for b in rig.data.bones]:
        raise ValueError("Joint order differs from the verified skeleton.")
    bones = rig.pose.bones
    pose = [(b.parent.matrix.inverted() @ b.matrix if b.parent else b.matrix) for b in bones]
    world = Matrix.Rotation(-pi / 2, 4, "X") @ rig.matrix_world
    np.testing.assert_allclose(np.array(world).T, UsdGeom.XformCache().GetLocalToWorldTransform(
        skeleton.GetPrim()), atol=1e-5)
    np.testing.assert_allclose(np.array(pose).transpose(0, 2, 1), skeleton.GetRestTransformsAttr().Get(), atol=1e-5)
    np.testing.assert_allclose(np.array([b.matrix_local for b in rig.data.bones]).transpose(0, 2, 1),
                               skeleton.GetBindTransformsAttr().Get(), atol=1e-5)

    root = "/Columbina/Pajamas"
    UsdSkel.Root.Define(stage, root).AddTransformOp().Set(Gf.Matrix4d(np.array(world).T.tolist()))
    for child in ("/Skeleton", "/Pose"):
        Sdf.CopySpec(source.GetRootLayer(), "/Columbina/Refined" + child, stage.GetRootLayer(), root + child)
    skel = UsdSkel.Skeleton.Get(stage, root + "/Skeleton")
    animation = UsdSkel.Animation.Get(stage, root + "/Pose")
    UsdSkel.BindingAPI.Apply(skel.GetPrim()).CreateAnimationSourceRel().SetTargets([animation.GetPath()])
    mesh = UsdGeom.Mesh.Define(stage, root + "/Body")
    binding = UsdSkel.BindingAPI.Apply(mesh.GetPrim())
    binding.CreateSkeletonRel().SetTargets([skel.GetPath()])
    binding.CreateGeomBindTransformAttr(Gf.Matrix4d(1))
    return mesh, binding, animation, {name: i for i, name in enumerate(names)}


def material(stage, work, source):
    path = "/Columbina/Looks/" + source.name.replace(".", "_")
    result = UsdShade.Material.Define(stage, path)
    types = Sdf.ValueTypeNames

    def shader(name, identifier):
        node = UsdShade.Shader.Define(stage, path + "/" + name)
        node.CreateIdAttr(identifier)
        return node

    surface = shader("Surface", "UsdPreviewSurface")
    result.CreateSurfaceOutput().ConnectToSource(surface.CreateOutput("surface", types.Token))
    color = surface.CreateInput("diffuseColor", types.Color3f)
    nodes = source.node_tree.nodes
    inputs = nodes["Principled BSDF"].inputs
    surface.CreateInput("roughness", types.Float).Set(inputs["Roughness"].default_value)
    if "Image Texture" not in nodes:
        color.Set(Gf.Vec3f(*inputs["Base Color"].default_value[:3]))
        return result

    image = nodes["Image Texture"].image
    filename = "textures/" + image.name.replace(".", "_") + ".png"
    (work / filename).write_bytes(image.packed_file.data)
    reader = shader("UV", "UsdPrimvarReader_float2")
    reader.CreateInput("varname", types.String).Set("st")
    tex = shader("Color", "UsdUVTexture")
    tex.CreateInput("file", types.Asset).Set(Sdf.AssetPath(filename))
    tex.CreateInput("sourceColorSpace", types.Token).Set("sRGB")
    tex.CreateInput("st", types.Float2).ConnectToSource(reader.CreateOutput("result", types.Float2))
    for axis in ("wrapS", "wrapT"):
        tex.CreateInput(axis, types.Token).Set("repeat")
    color.ConnectToSource(tex.CreateOutput("rgb", types.Float3))
    if inputs["Alpha"].is_linked:
        surface.CreateInput("opacity", types.Float).ConnectToSource(tex.CreateOutput("a", types.Float))
        surface.CreateInput("opacityThreshold", types.Float).Set(0.25)
    return result


def shape_data(obj, mesh, offset, targets):
    """Bake hair clearance and express sleeve motion relative to the lowered pose."""
    data = obj.data
    base = array(data.vertices, "co")
    points = base.copy()
    if data.shape_keys:
        for key in data.shape_keys.key_blocks[1:]:
            delta = array(key.data, "co") - base
            points += delta * key.value
            if obj.name in ("Head.Hair", "Head.Trim"):
                continue
            name = key.name
            if obj.name == "Pajamas.Top":
                name = SLEEVES[key.name]
                delta *= -key.value if "Lower" in name else 1.15
            indices = np.flatnonzero(np.any(abs(delta) > 1e-8, axis=1))
            shape = UsdSkel.BlendShape.Define(mesh.GetPrim().GetStage(), mesh.GetPath().AppendChild(name))
            shape.CreatePointIndicesAttr(Vt.IntArray.FromNumpy((indices + offset).astype(np.int32)))
            shape.CreateOffsetsAttr(Vt.Vec3fArray.FromNumpy(delta[indices]))
            targets[name] = shape.GetPath()
    if np.array_equal(points, base):
        return points, array(data.vertices, "normal")
    copy = data.copy()
    try:
        copy.vertices.foreach_set("co", points.ravel())
        copy.update()
        return points, array(copy.vertices, "normal")
    finally:
        bpy.data.meshes.remove(copy)


def export_pajamas(work, refined, output):
    layer = work / "Columbina.usdc"
    (work / "textures").mkdir()
    stage = Usd.Stage.CreateNew(str(layer))
    UsdGeom.SetStageUpAxis(stage, UsdGeom.Tokens.y)
    UsdGeom.SetStageMetersPerUnit(stage, 1)
    stage.SetDefaultPrim(UsdGeom.Xform.Define(stage, "/Columbina").GetPrim())
    mesh, binding, animation, joints = copy_rig(stage, refined)
    points, normals, triangles, uvs, indices, weights = [], [], [], [], [], []
    subsets = defaultdict(list)
    targets = {}
    vertex_offset = face_offset = 0
    for name in PARTS:
        obj = bpy.data.objects[name]
        data = obj.data
        np.testing.assert_allclose(obj.matrix_world, bpy.data.objects["Columbina.Rig"].matrix_world, atol=1e-5)
        data.calc_loop_triangles()
        faces = data.loop_triangles
        positions, directions = shape_data(obj, mesh, vertex_offset, targets)
        points.append(positions)
        normals.append(directions)
        triangles.append(array(faces, "vertices", 3, np.int32) + vertex_offset)
        corners = array(faces, "loops", 3, np.int32).ravel()
        uvs.append(array(data.uv_layers.active.data, "uv", 2)[corners])
        slots = array(faces, "material_index", 1, np.int32).ravel()
        for i, slot in enumerate(obj.material_slots):
            subsets[slot.material].extend((np.flatnonzero(slots == i) + face_offset).tolist())
        groups = [g.name for g in obj.vertex_groups]
        for vertex in data.vertices:
            row = [(joints[groups[g.group]], g.weight) for g in vertex.groups
                   if g.weight > 0 and groups[g.group].startswith("Joint_")]
            if len(row) > 4 or abs(sum(w for _, w in row) - 1) > 0.0001:
                raise ValueError(f"Invalid skin weights on {name} vertex {vertex.index}")
            indices.extend([i for i, _ in row] + [0] * (4 - len(row)))
            weights.extend([w for _, w in row] + [0.] * (4 - len(row)))
        vertex_offset += len(data.vertices)
        face_offset += len(faces)

    mesh.CreatePointsAttr(Vt.Vec3fArray.FromNumpy(np.vstack(points)))
    mesh.CreateFaceVertexCountsAttr(Vt.IntArray.FromNumpy(np.full(face_offset, 3, np.int32)))
    mesh.CreateFaceVertexIndicesAttr(Vt.IntArray.FromNumpy(np.vstack(triangles).ravel()))
    mesh.CreateSubdivisionSchemeAttr("none")
    mesh.CreateDoubleSidedAttr(True)
    mesh.CreateNormalsAttr(Vt.Vec3fArray.FromNumpy(np.vstack(normals)))
    mesh.SetNormalsInterpolation("vertex")
    uv = UsdGeom.PrimvarsAPI(mesh).CreatePrimvar("st", Sdf.ValueTypeNames.TexCoord2fArray, "faceVarying")
    uv.Set(Vt.Vec2fArray.FromNumpy(np.vstack(uvs)))
    for source, faces in subsets.items():
        subset = UsdGeom.Subset.CreateGeomSubset(mesh, source.name.replace(".", "_"), "face",
                                                 Vt.IntArray(faces), "materialBind", "partition")
        UsdShade.MaterialBindingAPI.Apply(subset.GetPrim()).Bind(material(stage, work, source))
    if set(targets) != {f"Face_{i:04}" for i in range(60)} | set(SLEEVES.values()):
        raise ValueError("Unexpected face or sleeve targets.")
    binding.CreateJointIndicesPrimvar(False, 4).Set(Vt.IntArray(indices))
    binding.CreateJointWeightsPrimvar(False, 4).Set(Vt.FloatArray(weights))
    binding.CreateBlendShapesAttr(list(targets))
    binding.CreateBlendShapeTargetsRel().SetTargets(list(targets.values()))
    animation.GetBlendShapesAttr().Set(list(targets))
    animation.GetBlendShapeWeightsAttr().Set([0.] * len(targets))
    stage.GetRootLayer().Save()
    with Sdf.ZipFileWriter.CreateNew(str(output)) as archive:
        archive.AddFile(str(layer), layer.name)
        for texture in sorted((work / "textures").glob("*.png")):
            archive.AddFile(str(texture), "textures/" + texture.name)


def main():
    reference = json.loads((STUDIES / "body-study-06/Wardrobe.json").read_text())["reference"]
    refined = STUDIES / "body-study-07/Columbina-Refined-07.usdz"
    project = STUDIES / "body-study-08/Columbina-Moonlight-08.blend"
    for path, expected in [
        (OUTPUT / "Columbina.usdz", reference["usdzSHA256"]),
        (refined, json.loads((refined.parent / "PoseSamples.json").read_text())["modelSHA256"]),
        (project, json.loads((project.parent / "Inspection.json").read_text())["projectSHA256"]),
    ]:
        if digest(path) != expected:
            raise ValueError(f"Revalidate the changed source before packaging {path.name}.")
    bpy.ops.wm.open_mainfile(filepath=str(project), use_scripts=False)
    bpy.context.scene.frame_set(1)
    bpy.context.view_layer.update()
    with tempfile.TemporaryDirectory() as folder:
        work = Path(folder)
        pajamas = work / "ColumbinaPajamas.usdz"
        export_pajamas(work, refined, pajamas)
        shutil.copyfile(refined, work / "ColumbinaRefined.usdz")
        profile = {"schemaVersion": 1, "referenceSHA256": reference["usdzSHA256"],
                   "pajamasSHA256": digest(pajamas), "refinedSHA256": digest(refined)}
        (work / "ColumbinaWardrobe.json").write_text(json.dumps(profile, indent=2) + "\n")
        for filename in (pajamas.name, "ColumbinaRefined.usdz", "ColumbinaWardrobe.json"):
            shutil.move(work / filename, OUTPUT / filename)


if __name__ == "__main__":
    main()
