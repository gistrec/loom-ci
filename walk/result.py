#!/usr/bin/env python3
"""Joins ./raw and the built.json files into ./result: result.json, walk.log, the pictures and the recordings."""
import hashlib, json, os, shutil
from pathlib import Path

env, result, errors = os.environ, Path("result"), []
result.mkdir(exist_ok=True)
sides, log, whole, builds = {}, [], True, {}
for side, word in (("base", "before"), ("head", "after")):
    raw, built = Path("raw") / side, Path(f"apps/app-{side}/built.json")
    build = json.loads(built.read_text()) if built.is_file() else {}
    builds[side] = build
    lines = lambda name: (raw / name).read_text().splitlines() if (raw / name).is_file() else []
    pictures = []
    for name in dict.fromkeys(lines("pictures.txt")):
        if (raw / f"{name}.jpg").is_file():
            shutil.copy(raw / f"{name}.jpg", result / f"{word}-{name}.jpg")
            pictures.append(f"{word}-{name}.jpg")
    films = []
    for film in map(json.loads, lines("films.jsonl")):
        name, kept = f"{word}-{film['name']}.mp4", raw / f"{film['name']}.mp4"
        if name in [one["name"] for one in films]:
            errors.append(f"the {side} has two recordings {film['name']}")
        elif not kept.is_file() or hashlib.sha256(kept.read_bytes()).hexdigest() != film["sha256"]:
            errors.append(f"the {side} has no recording {film['name']} as the step made it")
        else:
            shutil.copy(kept, result / name)
            films.append({"name": name, "sha256": film["sha256"], "seconds": film["seconds"]})
    for name in ("app.log", "output.txt"):
        if (raw / name).is_file():
            shutil.copy(raw / name, result / f"{word}-{name}")
    if Path(f"apps/app-{side}/build.log").is_file():
        shutil.copy(f"apps/app-{side}/build.log", result / f"{word}-build.log")
    steps = [json.loads(line) for line in lines("steps.jsonl")]
    rounds, rest = [json.loads(line) for line in lines("rest.jsonl")], None
    # A base may be broken, that is what some changes repair. If its app was not there from the start of the round to its end, it only has no measurement.
    errors += [f"the {side} was not measured in full, {one['name']} {one['round']}: {reason}" for one in rounds if side == "head" or one["there"] for reason in one["unread"]]
    errors += [f"the {side}: {reason}" for reason in lines("refused.txt")]
    if rounds and all(one["ok"] for one in rounds):
        rest = {}
        for one in rounds:
            rest.setdefault(one["name"], []).append({key: one[key] for key in ("wall", "cpu", "processes", "counted", "parts", "unread")})
    elif rounds and side == "head":
        errors.append("the head was not measured at rest: it ended or its window was not minimised")
    sides[side] = {"commit": build.get("commit"), "build_exit": build.get("build_exit"), "build_run": build.get("run"), "telegram_ios": build.get("telegram_ios"), "started": (raw / "started").is_file(), "steps": steps, "pictures": pictures, "films": films, "rest": rest, "outlived": lines("outlived.txt")}
    log += [f"[{side}] commit {build.get('commit')}, build exit {build.get('build_exit')}"] + lines("walk.txt") + [""]
    whole = whole and (raw / "done").is_file()
    if build.get("commit") != env["BASE" if side == "base" else "HEAD"]:
        errors.append(f"the app of the {side} is not of the commit that was asked for")
head = sides["head"]
from_store = {name: builds["head"].get(name) for name in ("base_run", "base_artifact", "base_manifest_sha256")}
if head["build_run"] != int(env["BUILD_RUN"]): errors.append("the head was not built in the run that was asked for")
if sides["base"]["build_run"] != (from_store["base_run"] or int(env["BUILD_RUN"])): errors.append("the base is not the one in whose tree the head was built")
if not head["telegram_ios"] or head["telegram_ios"] != sides["base"]["telegram_ios"]: errors.append("the two sides have another telegram-ios")
if head["build_exit"] != 0: errors.append("the head did not build")
if not head["started"]: errors.append("the head did not start")
errors += [f"the head failed: {step['name']}" for step in head["steps"] if not step["ok"]]
if [step["name"] for step in head["steps"]] != [step["name"] for step in sides["base"]["steps"]]: errors.append("the two sides did not do the same steps")
base = sides["base"]
base_ran = base["started"] and all(step["ok"] for step in base["steps"])
if base["rest"] is not None and head["rest"] is None or base["rest"] is None and head["rest"] is not None and base_ran: errors.append("only one side was measured at rest")
if not head["steps"]: errors.append("the head did no steps")
if not whole: errors.append("the steps did not reach their end")
steps_file = env["STEPS"]
(result / "walk.log").write_text("\n".join(log))
(result / "result.json").write_text(json.dumps({
    "id": env["ID"], "run": int(env["GITHUB_RUN_ID"]), "ci_sha": env["CI_SHA"], "repo": env["REPO"], "base": env["BASE"], "head": env["HEAD"], "system": env["SYSTEM"],
    "steps_file": steps_file, "steps_sha256": hashlib.sha256(Path(steps_file).read_bytes()).hexdigest(), "build_run": int(env["BUILD_RUN"]), **from_store,
    "finished": whole, "errors": errors, "sides": sides}, indent=1) + "\n")
print("\n".join(log), json.dumps(errors, indent=1), sep="\n")
