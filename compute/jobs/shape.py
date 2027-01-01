import gc
import os
import sys

from job import Clock, folders, inside, required

for name, value in {"OPENCV_IO_ENABLE_OPENEXR": "1", "PYTORCH_CUDA_ALLOC_CONF": "expandable_segments:True",
                    "ATTN_BACKEND": "sdpa", "SPARSE_ATTN_BACKEND": "xformers",
                    "SPARSE_CONV_BACKEND": "flex_gemm"}.items():
    os.environ.setdefault(name, value)


MODES = {1024: "1024_cascade", 1536: "1536_cascade"}


class Unused:
    def __init__(self, *_, **__):
        pass

    def to(self, *_, **__):
        return self

    cpu = cuda = to

    def __call__(self, _):
        raise RuntimeError("the picture must already have a clear background")


def cut_out(items, source, target):
    from PIL import Image
    from rembg import new_session, remove

    session = new_session("birefnet-general")
    for item in items:
        picture = Image.open(inside(source, item["image"]))
        if picture.mode != "RGBA":
            picture = remove(picture.convert("RGB"), session=session)
        picture.save(inside(target, item["name"] + "_input.png"))


def main():
    source, target, request = folders()
    clock, items = Clock(target), request["items"]
    cut_out(items, source, target)
    clock.mark("cut out")
    sys.path.insert(0, required("TRELLIS_HOME"))
    import o_voxel
    import torch
    import trellis2.pipelines.rembg as background
    from PIL import Image

    background.BiRefNet = Unused
    from trellis2.pipelines import Trellis2ImageTo3DPipeline

    pipeline = Trellis2ImageTo3DPipeline.from_pretrained(required("TRELLIS_WEIGHTS"))
    pipeline.cuda()
    clock.mark("load")
    for item in items:
        name = item["name"]
        with Image.open(target / f"{name}_input.png") as picture:
            mesh = pipeline.run(picture, seed=item.get("seed", 42), pipeline_type=MODES[item.get("detail", 1024)])[0]
        clock.mark(name + " model")
        print(name, "raw faces", len(mesh.faces), flush=True)
        pipeline.cpu()
        torch.cuda.empty_cache()
        mesh.simplify(item.get("presimplify", 2000000))
        common = dict(vertices=mesh.vertices, faces=mesh.faces, attr_volume=mesh.attrs, coords=mesh.coords,
                      attr_layout=mesh.layout, voxel_size=mesh.voxel_size, remesh=True, remesh_band=1,
                      remesh_project=0, aabb=[[-0.5, -0.5, -0.5], [0.5, 0.5, 0.5]], texture_size=item.get("pixels", 2048))
        full = o_voxel.postprocess.to_glb(decimation_target=item.get("full_faces", 200000), **common)
        full.export(str(target / f"{name}_full.glb"), extension_webp=not item.get("lossless", False))
        print(name, "full faces", len(full.faces), flush=True)
        if item.get("faces"):
            low = o_voxel.postprocess.to_glb(decimation_target=item["faces"], **common)
            low.export(str(target / f"{name}_low.glb"))
            print(name, "low faces", len(low.faces), flush=True)
        clock.mark(name + " mesh")
        del mesh, common
        gc.collect()
        torch.cuda.empty_cache()
        pipeline.cuda()


if __name__ == "__main__":
    main()
