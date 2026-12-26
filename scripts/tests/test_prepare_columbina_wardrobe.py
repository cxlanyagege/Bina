"""Compare the installed pajamas package with the local fitted Blender action."""

import importlib.util
import math
from pathlib import Path
import unittest

import bpy
from mathutils import Matrix
import numpy as np
from pxr import Usd, UsdGeom, UsdSkel

spec = importlib.util.spec_from_file_location("wardrobe", Path(__file__).resolve().parents[1] / "prepare-columbina-wardrobe.py")
wardrobe = importlib.util.module_from_spec(spec)
spec.loader.exec_module(wardrobe)


class WardrobeExportTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        project = wardrobe.STUDIES / "body-study-08/Columbina-Moonlight-08.blend"
        if not project.exists():
            raise unittest.SkipTest("The local Moonlight study is unavailable.")
        bpy.ops.wm.open_mainfile(filepath=str(project), use_scripts=False)
        cls.parts = [bpy.data.objects[name] for name in wardrobe.PARTS]
        cls.stage = Usd.Stage.Open(str(wardrobe.OUTPUT / "ColumbinaPajamas.usdz"))
        cls.mesh = UsdGeom.Mesh.Get(cls.stage, "/Columbina/Pajamas/Body")
        cls.points = np.array(cls.mesh.GetPointsAttr().Get())
        cls.shapes = {p.GetName(): UsdSkel.BlendShape(p) for p in cls.mesh.GetPrim().GetChildren()
                      if p.IsA(UsdSkel.BlendShape)}

    def apply_shape(self, points, name, amount):
        shape = self.shapes[name]
        points[np.array(shape.GetPointIndicesAttr().Get())] += np.array(shape.GetOffsetsAttr().Get()) * amount

    def test_topology_uvs_material_partition_and_facial_targets(self):
        triangles = np.array(self.mesh.GetFaceVertexIndicesAttr().Get())
        uv = np.array(UsdGeom.PrimvarsAPI(self.mesh).GetPrimvar("st").Get())
        subsets = [np.array(UsdGeom.Subset(p).GetIndicesAttr().Get()) for p in self.mesh.GetPrim().GetChildren()
                   if p.IsA(UsdGeom.Subset)]
        np.testing.assert_array_equal(np.sort(np.concatenate(subsets)), np.arange(len(triangles) // 3))
        vertex = corner = 0
        for obj in self.parts:
            data = obj.data
            data.calc_loop_triangles()
            indices = wardrobe.array(data.loop_triangles, "vertices", 3, np.int32).ravel()
            loops = wardrobe.array(data.loop_triangles, "loops", 3, np.int32).ravel()
            end = corner + len(loops)
            np.testing.assert_array_equal(triangles[corner:end], indices + vertex)
            np.testing.assert_array_equal(uv[corner:end], wardrobe.array(data.uv_layers.active.data, "uv", 2)[loops])
            if obj.name == "Head.Face":
                for key in data.shape_keys.key_blocks[1:]:
                    points = self.points.copy()
                    self.apply_shape(points, key.name, 1)
                    np.testing.assert_allclose(points[vertex:vertex + len(data.vertices)],
                                               wardrobe.array(key.data, "co"), atol=1e-6)
            vertex += len(data.vertices)
            corner = end
        self.assertEqual(vertex, len(self.points))
        self.assertEqual(corner, len(triangles))

    def test_skinning_and_sleeve_corrections_follow_the_fitted_action(self):
        binding = UsdSkel.BindingAPI(self.mesh.GetPrim())
        indices = np.array(binding.GetJointIndicesPrimvar().Get()).reshape(-1, 4)
        weights = np.array(binding.GetJointWeightsPrimvar().Get()).reshape(-1, 4)
        skeleton = UsdSkel.Skeleton.Get(self.stage, "/Columbina/Pajamas/Skeleton")
        inverse_bind = np.linalg.inv(np.array(skeleton.GetBindTransformsAttr().Get()).transpose(0, 2, 1))
        world = np.array(UsdGeom.XformCache().GetLocalToWorldTransform(skeleton.GetPrim())).T
        bones = bpy.data.objects["Columbina.Rig"].pose.bones
        for frame in (1, 9, 25, 41, 49, 77, 89, 113, 125, 137, 149, 173, 185):
            with self.subTest(frame=frame):
                bpy.context.scene.frame_set(frame)
                bpy.context.view_layer.update()
                skin = world @ np.array([np.array(b.matrix) for b in bones]) @ inverse_bind
                points = self.points.copy()
                for side, joint, sign, lowered in (("L", 177, 1, 0.99978757), ("R", 320, -1, 0.99978739)):
                    q = bones[joint].matrix_basis.to_quaternion()
                    angle = math.remainder(2 * math.atan2(q.x, q.w) * sign, 2 * math.pi)
                    release = np.clip(1 + angle * 2.20368383 / lowered, 0, 1)
                    lift = np.clip(angle * 1.97571653 / 1.15, 0, 1)
                    self.apply_shape(points, "Body_Release_Lower_" + side, release)
                    self.apply_shape(points, "Body_Lift_" + side, lift)
                # Evaluate four joint influences per point in the package's Y-up frame.
                homogeneous = np.c_[points, np.ones(len(points))]
                actual = np.einsum("nj,njxy,ny->nx", weights, skin[indices], homogeneous)[:, :3]
                expected = []
                for obj in self.parts:
                    evaluated = obj.evaluated_get(bpy.context.evaluated_depsgraph_get())
                    transform = np.array(Matrix.Rotation(-math.pi / 2, 4, "X") @ evaluated.matrix_world)
                    coords = wardrobe.array(evaluated.data.vertices, "co")
                    expected.append(coords @ transform[:3, :3].T + transform[:3, 3])
                error = np.linalg.norm(actual - np.vstack(expected), axis=1)
                self.assertLess(error.max(), 0.00001)


if __name__ == "__main__":
    unittest.main(argv=[__file__], verbosity=2)
