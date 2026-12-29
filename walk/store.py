#!/usr/bin/env python3
"""The store of built bases: artifacts of earlier runs of this workflow, each described by a manifest.

store.py take   finds a stored base that matches in every field and unpacks it, or says why there is none
store.py pack   packs the base that was just built into ./store/pack
store.py close  writes ./store/manifest.json, after the upload has given the artifact its id and digest
store.py flags build.py|package.py   prints the arguments of one program, one per line
store.py ios    prints the commit of telegram-ios that take chose for both sides"""
import hashlib, json, os, re, shutil, subprocess, sys, tarfile, urllib.error, urllib.request, zipfile
from pathlib import Path

FLAGS = {"build.py": ["--configuration", "release", "--sample-account"], "package.py": ["--configuration", "release", "--tree", "packages/TelegramHost"]}
WORKFLOW = ".github/workflows/real-app.yml"
RECIPE = [WORKFLOW, "walk/build.sh", "walk/inputs.sh", "walk/store.py", "walk/tools.sh"]
# The public copy of telegram-ios. Both sides are built with its newest commit at the time of the newest commit of loom in the base.
IOS = ("TelegramMessenger/Telegram-iOS", "loom-macos-pin")
ENGINE = Path("source/packages/TelegramHost/.build/engine")
STORE, PACK, BUILT = Path("store"), Path("store/pack"), Path("built/base")
# What a manifest has besides the fields that are recomputed here. Every one has to be there and not null.
MORE = ("run", "run_attempt", "ci_sha", "key", "build_exit", "artifact", "tree_sha256", "app_sha256")
env = os.environ


def text(*command, **options):
    return subprocess.run(command, check=True, text=True, stdout=subprocess.PIPE, **options).stdout


def digest(chunks):
    found = hashlib.sha256()
    for chunk in chunks:
        found.update(chunk)
    return found.hexdigest()


def chunks(file):
    while part := file.read(1 << 22):
        yield part


def file_digest(path):
    with open(path, "rb") as file:
        return digest(chunks(file))


def sealed(value):
    return digest([json.dumps(value, sort_keys=True).encode()])


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *_):
        return None


def request(path):
    return urllib.request.Request(f"https://api.github.com/repos/{path}", headers={"Authorization": f"Bearer {env['GH_TOKEN']}", "Accept": "application/vnd.github+json"})


def api(path):
    with urllib.request.urlopen(request(path), timeout=60) as answer:
        return json.load(answer)


def download(artifact, target):
    """Writes the zip of the artifact to target and returns the digest of what arrived."""
    try:
        urllib.request.build_opener(NoRedirect).open(request(f"{env['GITHUB_REPOSITORY']}/actions/artifacts/{artifact}/zip"), timeout=60)
        raise LookupError("GitHub gave no address for the artifact")
    except urllib.error.HTTPError as answer:
        if answer.code != 302:
            raise
        address = answer.headers["Location"]
    found = hashlib.sha256()
    with urllib.request.urlopen(address, timeout=300) as source, open(target, "wb") as file:
        for part in chunks(source):
            found.update(part)
            file.write(part)
    return "sha256:" + found.hexdigest()


def ios():
    # A base may be a commit of ours, later than its loom.
    date = api(f"{env['REPO']}/compare/loom...{env['BASE']}?per_page=1")["merge_base_commit"]["commit"]["committer"]["date"]
    found = [(one["sha"], one["commit"]["committer"]["date"]) for one in api(f"{IOS[0]}/commits?sha={IOS[1]}&until={date}&per_page=1")]
    if len(found) != 1 or not re.fullmatch("[0-9a-f]{40}", found[0][0]) or found[0][1] > date:
        raise LookupError(f"no telegram-ios for a loom of {date}: {found}")
    print(f"telegram-ios {found[0][0]} of {found[0][1]}, for a loom of {date}", flush=True)
    return found[0][0]


def expected():
    """Everything about a base that is known before it is built."""
    packages = sorted(text("dpkg-query", "-W", "-f", "${Package} ${Version} ${Architecture}\n").splitlines())
    image = json.loads(Path("/host/image/imagedata.json").read_text())
    return {
        "repo": env["REPO"], "base": env["BASE"], "tree": api(f"{env['REPO']}/commits/{env['BASE']}")["commit"]["tree"]["sha"], "system": env["SYSTEM"],
        "telegram_ios": ios(),
        "recipe": {path: text("git", "hash-object", path).strip() for path in RECIPE}, "flags": FLAGS,
        "container": re.search(r"^ *image: (\S+@sha256:[0-9a-f]{64})$", Path(WORKFLOW).read_text(), re.M)[1],
        "runner_image": " ".join(line for one in image for line in one["detail"].splitlines()),
        "packages": digest(["\n".join(packages).encode()]),
        "swift": text("swift", "--version", stderr=subprocess.DEVNULL).strip(), "rust": text("rustc", "--version").strip(),
    }


def unpacked():
    """What can only be read from the tree itself, after the build and again after unpacking."""
    source = Path("source")
    # Folders that git does not know are products of the build. Their checkouts are fixed by Package.resolved and Cargo.lock.
    places = sorted({Path(folder) for folder, folders, files in walk(source) if ".git" in folders + files} - {source})
    engine = hashlib.sha256()
    for folder, folders, files in walk(ENGINE, skip=(ENGINE / "native/target",)):
        for name in sorted(files + [one for one in folders if (Path(folder) / one).is_symlink()]):
            path = Path(folder) / name
            engine.update(f"{path.relative_to(ENGINE)}\0{os.readlink(path) if path.is_symlink() else file_digest(path)}\n".encode())
    return {
        "head": text("git", "-C", "source", "rev-parse", "HEAD").strip(),
        "submodules": {str(path.relative_to(source)): text("git", "-C", str(path), "rev-parse", "HEAD").strip() for path in places},
        "engine": {"tree": text("git", "-C", "source", "rev-parse", "HEAD:tools/engine").strip(), "sha256": engine.hexdigest()},
    }


def walk(top, skip=()):
    for folder, folders, files in os.walk(top):
        folders[:] = sorted(one for one in folders if Path(folder) / one not in skip and (one != ".build" or top == ENGINE))
        yield folder, folders, files
        folders[:] = [one for one in folders if one != ".git"]


def differences(manifest, wanted):
    return [name for name in wanted if manifest.get(name) is None or manifest[name] != wanted[name]] + [name for name in MORE if manifest.get(name) is None]


def check_run(run):
    """The run has to be ours, started by hand, of this workflow, and its build job has to be green."""
    ours = env["GITHUB_REPOSITORY"]
    found = api(f"{ours}/actions/runs/{run}")
    if found["event"] != "workflow_dispatch" or found["path"].split("@")[0] != WORKFLOW or found["repository"]["full_name"] != ours or found["head_repository"]["full_name"] != ours:
        raise LookupError("it is not a run of this workflow that we started")
    jobs = api(f"{ours}/actions/runs/{run}/jobs?filter=latest")["jobs"]
    if [job["conclusion"] for job in jobs if job["name"] == "build"] != ["success"]:
        raise LookupError("its job build is not green")
    return found


def fetch(stored, wanted, key):
    ours, run = env["GITHUB_REPOSITORY"], stored["workflow_run"]["id"]
    found = check_run(run)
    small = [one for one in api(f"{ours}/actions/runs/{run}/artifacts?name=base-manifest")["artifacts"] if not one["expired"]]
    if len(small) != 1:
        raise LookupError("it has no single manifest")
    if download(small[0]["id"], STORE / "manifest.zip") != small[0]["digest"]:
        raise LookupError("the manifest is not the one that was uploaded")
    with zipfile.ZipFile(STORE / "manifest.zip") as file:
        (STORE / "manifest.json").write_bytes(file.read("manifest.json"))
    manifest = json.loads((STORE / "manifest.json").read_text())
    named = {name: stored[name] for name in ("id", "name", "digest")}
    different = differences(manifest, wanted | {"key": key, "build_exit": 0, "run": run, "ci_sha": found["head_sha"], "head": wanted["base"], "artifact": named})
    if different:
        raise LookupError(f"the manifest differs in {', '.join(different)}")
    if download(stored["id"], STORE / "base.zip") != stored["digest"]:
        raise LookupError("the stored base is not the one that was uploaded")
    with zipfile.ZipFile(STORE / "base.zip") as file:
        with file.open("app.tar") as app, open(STORE / "app.tar", "wb") as copy:
            shutil.copyfileobj(app, copy)
        if file_digest(STORE / "app.tar") != manifest["app_sha256"]:
            raise LookupError("the app is another one")
        seen, tar = hashlib.sha256(), subprocess.Popen(["tar", "--zstd", "-xpf", "-"], stdin=subprocess.PIPE)
        with file.open("tree.tar.zst") as tree:
            for part in chunks(tree):
                seen.update(part)
                tar.stdin.write(part)
        tar.stdin.close()
        if tar.wait() or seen.hexdigest() != manifest["tree_sha256"]:
            raise LookupError("the tree is another one")
    (STORE / "base.zip").unlink()
    different = differences(manifest, unpacked())
    if different:
        raise LookupError(f"the unpacked tree differs in {', '.join(different)}")
    BUILT.parent.mkdir(exist_ok=True)
    with tarfile.open(STORE / "app.tar") as file:
        file.extractall(BUILT.parent, filter="data")
    (STORE / "app.tar").unlink()


def output(**values):
    with open(env["GITHUB_OUTPUT"], "a") as file:
        file.writelines(f"{name}={value}\n" for name, value in values.items())


def take():
    STORE.mkdir(exist_ok=True)
    wanted = expected()
    key = sealed(wanted)
    name = f"base-{key[:40]}"
    (STORE / "expected.json").write_text(json.dumps(wanted | {"key": key}, indent=1))
    print(json.dumps(wanted, indent=1), name, sep="\n", flush=True)
    stored = [one for one in api(f"{env['GITHUB_REPOSITORY']}/actions/artifacts?name={name}&per_page=100")["artifacts"] if not one["expired"]]
    for one in sorted(stored, key=lambda one: one["created_at"], reverse=True)[:3]:
        run = one["workflow_run"]["id"]
        try:
            fetch(one, wanted, key)
        except (LookupError, OSError, ValueError, zipfile.BadZipFile, tarfile.TarError, subprocess.CalledProcessError) as reason:
            print(f"::warning::the base of run {run} is not used: {reason}", flush=True)
            for left in (Path("source"), BUILT):
                shutil.rmtree(left, ignore_errors=True)
            for left in STORE.glob("*.zip"):
                left.unlink()
            continue
        print(f"The base comes from run {run}", flush=True)
        return output(taken="true", name=name)
    (STORE / "manifest.json").unlink(missing_ok=True)
    print("No stored base fits, it is built here", flush=True)
    output(taken="false", name=name)


def pack():
    built = json.loads((BUILT / "built.json").read_text())
    if built["build_exit"] != 0:
        return output(packed="false")
    PACK.mkdir(parents=True)
    with tarfile.open(PACK / "app.tar", "w") as file:
        file.add(BUILT, "base")
    # The times stay exact to the nanosecond, which only this format keeps: the build decides by them what to compile again.
    subprocess.run(["tar", "--format=posix", "--use-compress-program=zstd -T0 -3", "-cf", str(PACK / "tree.tar.zst"), "source"], check=True)
    facts = json.loads((STORE / "expected.json").read_text()) | unpacked()
    facts |= {"run": built["run"], "run_attempt": int(env["GITHUB_RUN_ATTEMPT"]), "ci_sha": built["ci_sha"], "build_exit": 0}
    facts |= {"tree_sha256": file_digest(PACK / "tree.tar.zst"), "app_sha256": file_digest(PACK / "app.tar")}
    (STORE / "facts.json").write_text(json.dumps(facts))
    output(packed="true")


def close():
    named = {"id": int(env["ARTIFACT_ID"]), "name": env["ARTIFACT_NAME"], "digest": "sha256:" + env["ARTIFACT_DIGEST"].removeprefix("sha256:")}
    shutil.rmtree(PACK)
    (STORE / "manifest.json").write_text(json.dumps(json.loads((STORE / "facts.json").read_text()) | {"artifact": named}, indent=1) + "\n")


if __name__ == "__main__":
    if sys.argv[1] == "ios":
        print(json.loads((STORE / "expected.json").read_text())["telegram_ios"])
    elif sys.argv[1] == "flags":
        print(*FLAGS[sys.argv[2]], sep="\n")
    else:
        {"take": take, "pack": pack, "close": close}[sys.argv[1]]()
