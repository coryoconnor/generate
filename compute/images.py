import pathlib

import modal

HERE = pathlib.Path(__file__).parent
COMFY = "c6350a836ef6d76b9456adc068da868fcbb69a97"
TRELLIS = "75fbf0183001ed9876c8dbb35de6b68552ee08bd"
CUMESH = "12289e1062f0603f2f0d0771b02e1395d247f26f"
RASTER = "253ac4fcea7de5f396371124af597e6cc957bfae"
FLEX = "6dd94a859c26ee8246888502eada3dd8ad85532e"
BLENDER = "blender-4.5.10-linux-x64"
ZEROED = (r"sed -i -E 's/^( *)__device__ (__forceinline__ Vec3f(::Vec3f)?\(\))/\1__host__ __device__ \2/' src/dtypes.cuh && "
          r"test $(grep -cE '__host__ __device__ __forceinline__ Vec3f(::Vec3f)?\(\)' src/dtypes.cuh) = 2")
WHEELS = "https://download.pytorch.org/whl/cu128"


def clone(url, commit, folder):
    return (f"git init -q {folder} && cd {folder} && git remote add origin {url} && "
            f"git fetch -q --depth 1 origin {commit} && git checkout -q FETCH_HEAD")


def with_jobs(image):
    return image.add_local_dir(HERE / "jobs", "/jobs", ignore=["__pycache__"]).add_local_python_source("images")


def link(job, kind):
    return f"rm -rf /comfy/models/{kind} && ln -s /models/{job}/{kind} /comfy/models/{kind}"


comfy = (
    modal.Image.debian_slim(python_version="3.12").apt_install("git", "libgl1", "libglib2.0-0")
    .pip_install("torch==2.11.0", "torchvision==0.26.0", "torchaudio==2.11.0", index_url=WHEELS)
    .run_commands(clone("https://github.com/comfyanonymous/ComfyUI.git", COMFY, "/comfy"))
    .run_commands("pip install -r /comfy/requirements.txt numpy==2.5.5 transformers==5.27.1 tokenizers==0.23.3"))
COMFY_ENVIRONMENT = {"COMFY_HOME": "/comfy", "COMFY_PYTHON": "python"}

painting = with_jobs(
    comfy.run_commands(link("paint", "diffusion_models"), link("paint", "text_encoders"), link("paint", "vae"))
    .env(COMFY_ENVIRONMENT))

sounding = with_jobs(
    comfy.run_commands(link("sound", "checkpoints"), link("sound", "text_encoders")).env(COMFY_ENVIRONMENT))

shaping = with_jobs(
    modal.Image.from_registry("nvidia/cuda:12.8.1-devel-ubuntu22.04", add_python="3.11")
    .apt_install("git", "build-essential", "libgl1", "libglib2.0-0", "libjpeg-dev")
    .pip_install("torch==2.8.0", "torchvision==0.23.0", index_url=WHEELS)
    .pip_install("xformers==0.0.32.post2", index_url=WHEELS)
    .pip_install("numpy==2.4.6", "pillow==13.0.0", "transformers==4.57.6", "huggingface-hub==0.36.2",
                 "opencv-python-headless==4.14.0.94", "trimesh==5.2.5", "scipy==1.17.1", "imageio==2.38.2",
                 "easydict==1.15", "tqdm==4.70.2", "kornia==0.9.2", "timm==1.0.32", "zstandard==0.26.0",
                 "rembg==2.0.91", "onnxruntime==1.32.0", "safetensors==0.8.0",
                 "einops==0.8.2", "setuptools==84.2.1", "wheel", "ninja", "packaging")
    .pip_install("utils3d @ git+https://github.com/EasternJournalist/utils3d.git"
                 "@9a4eb15e4021b67b12c460c7057d642626897ec8")
    .run_commands(*(clone(f"https://github.com/{source}.git", commit, f"/src/{name}")
                    + " && git submodule update -q --init --recursive"
                    for source, commit, name in (("NVlabs/nvdiffrast", RASTER, "raster"),
                                                 ("JeffreyXiang/CuMesh", CUMESH, "cumesh"),
                                                 ("JeffreyXiang/FlexGEMM", FLEX, "flex"),
                                                 ("microsoft/TRELLIS.2", TRELLIS, "trellis"))))
    .run_commands("cd /src/cumesh && " + ZEROED)
    .run_commands(*(f"pip install --no-build-isolation --no-deps /src/{name}"
                    for name in ("raster", "cumesh", "flex", "trellis/o-voxel")),
                  env={"TORCH_CUDA_ARCH_LIST": "8.0;8.6;8.9", "BUILD_TARGET": "cuda", "CUDA_HOME": "/usr/local/cuda", "CC": "gcc",
                       "CXX": "g++", "LDSHARED": "gcc -shared -pthread", "LDCXXSHARED": "g++ -shared -pthread"})
    .env({"TRELLIS_HOME": "/src/trellis", "TRELLIS_WEIGHTS": "/models/shape/trellis",
          "REMBG_HOME": "/models/shape/cutout", "HF_HUB_OFFLINE": "1"}))

modelling = with_jobs(
    modal.Image.debian_slim(python_version="3.12")
    .apt_install("curl", "xz-utils", "libxi6", "libxxf86vm1", "libxfixes3", "libxrender1", "libxkbcommon0", "libsm6",
                 "libice6", "libgl1", "libegl1", "libgl1-mesa-dri", "libegl-mesa0", "libgomp1")
    .run_commands(f"cd /opt && curl -fsSO https://download.blender.org/release/Blender4.5/{BLENDER}.tar.xz && "
                  f"curl -fsS https://download.blender.org/release/Blender4.5/blender-4.5.10.sha256 | "
                  f"grep '{BLENDER}.tar.xz' | sha256sum -c - && tar xf {BLENDER}.tar.xz && rm {BLENDER}.tar.xz && "
                  f"ln -s /opt/{BLENDER}/blender /usr/local/bin/blender")
    .env({"NVIDIA_DRIVER_CAPABILITIES": "all"}))

solving = with_jobs(
    modal.Image.debian_slim(python_version="3.12").pip_install("numpy==2.4.6", "scipy==1.17.1", "scikit-image==0.26.0"))

scripting = with_jobs(
    modal.Image.debian_slim(python_version="3.12")
    .pip_install("numpy==2.2.6", "scipy==1.15.3", "pillow==12.3.0", "opencv-python-headless==5.1.0.95"))

IMAGES = {"flux": painting, "stable-audio": sounding, "trellis": shaping, "blender": modelling,
          "scikit-image": solving, "python": scripting}
