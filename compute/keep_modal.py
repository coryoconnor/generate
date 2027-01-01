import modal


def volume(place):
    return modal.Volume.from_name(place["volume"], create_if_missing=True)


def put(place, name, path):
    with volume(place).batch_upload() as batch:
        batch.put_file(str(path), f"/{name}")


def get(place, name, path):
    try:
        with path.open("wb") as out:
            for part in volume(place).read_file(name):
                out.write(part)
    except (FileNotFoundError, modal.exception.NotFoundError):
        return False
    return True
