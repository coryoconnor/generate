import json


def request_for(job, source):
    request = json.loads((source / "request.json").read_text(encoding="utf-8"))
    return {**request, "models": {**job.get("models", {}), **request.get("models", {})}}


def receipt(target, service, kind, job, seconds, dollars, **more):
    record = {"service": service, "kind": kind, "seconds": round(seconds, 1), "dollars": round(dollars, 4),
              "models": job.get("models", {}), **more}
    (target / "receipt.json").write_text(json.dumps(record, indent=2) + "\n", encoding="utf-8")
    print(f"{kind} on {service}: {seconds:.0f} s, ${dollars:.3f} -> {target}", flush=True)
