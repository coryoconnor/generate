import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import bpy
from job import Clock, folders, inside
from stage import Stage


def movie(render):
    settings = render.image_settings
    if hasattr(settings, "media_type"):
        settings.media_type = "VIDEO"
    settings.file_format = "FFMPEG"
    render.ffmpeg.format, render.ffmpeg.codec = "MPEG4", "H264"
    render.ffmpeg.constant_rate_factor, render.ffmpeg.audio_codec = "PERC_LOSSLESS", "NONE"
    render.use_file_extension = False


def main():
    source, target, request = folders()
    clock = Clock(target)
    for item in request["items"]:
        rate = item.get("rate", 30)
        frames = max(1, round(item.get("seconds", 6) * rate))
        stage = Stage(source, target, item, True, item.get("width", 1920), item.get("height", 1080),
                      rate, frames)
        scene, start, degrees = stage.scene, item.get("start", 35), item.get("degrees", 360)
        for frame in range(frames):
            stage.look(start + degrees * frame / frames)
            stage.camera.keyframe_insert("location", frame=frame)
            stage.camera.keyframe_insert("rotation_euler", frame=frame)
        scene.frame_start, scene.frame_end = 0, frames - 1
        movie(scene.render)
        path = inside(target, f"{item['name']}.mp4")
        scene.render.filepath = str(path)
        bpy.ops.render.render(animation=True)
        if not path.is_file() or not path.open("rb").read(1):
            raise SystemExit(f"{item['name']}: Blender wrote no film")
        clock.mark(item["name"])


main()
