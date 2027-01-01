# tests/live/field under `boink dev` as a DVUI app: the running game takes a changed map, and the picture shows it.
#   python3 -I tests/live/field_dvui.py BOINK ROC
#
# The app is linked with the host of the spec runner, which has a GPU surface with no window. Its script saves the picture
# again and again, and each `dev` step prints the text of the window.
#
# | Change of Field.rocl | Expected |
# | --- | --- |
# | the wood goes away | no build and no new start. The map, the grid and the mesh have it, and the meadow shows |
# | an outline that crosses itself | no build. The last good map stays, and `boink dev` tells the line |
# | the wood comes back | the picture of the start |
# | another depth of the pond | no build. The bed, the pace in the water and the picture have it |
#
# It needs `zig build -Dgpu dvui-spec-host` and `zig build media-libs`.
import os, re, shutil, signal, subprocess, sys, time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
WORK = os.path.join(ROOT, ".tmp/live/field-dvui")
HOST = os.path.join(ROOT, "zig-out/dvui-spec-host")
WOOD = "[(236, 236), (276, 236), (276, 276), (236, 276)]"
AWAY = "[(136, 136), (176, 136), (176, 176), (136, 176)]"
CROSSED = "[(236, 236), (276, 276), (276, 236), (236, 276)]"
fails = 0


def check(ok, what):
    global fails
    print(f"{'PASS' if ok else 'FAIL'} {what}", flush=True)
    fails += not ok


def read(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read()


def write(path, text):
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


def main():
    boink, roc = map(os.path.abspath, sys.argv[1:3])
    shutil.rmtree(WORK, ignore_errors=True)
    # As deep as tests/live/field, because the headers have relative paths.
    shutil.copytree(os.path.join(ROOT, "tests/live/field"), WORK, ignore=shutil.ignore_patterns(".boink"))
    source, log = os.path.join(WORK, "Field.rocl"), WORK + ".log"
    # Beside the app: `boink dev` watches its folder.
    steps, picture, link = (f"{WORK}.{n}" for n in ("steps.txt", "ppm", "link.sh"))
    if os.path.exists(picture):
        os.remove(picture)
    first = read(source)
    zig, assets = os.path.join(ROOT, "tools/zig/zig"), os.path.join(WORK, ".boink/dvui.live/assets")
    write(link, f'#!/bin/sh\ncp "$1" "$1.a" && "{zig}" cc -o "$2" "{HOST}/host.o" "$1.a" -lm; c=$?; rm -f "$1.a"\nmkdir -p "$(dirname "$2")/assets"; cp -R "{assets}/." "$(dirname "$2")/assets/"; exit $c\n')
    os.chmod(link, 0o755)
    turn = f"dev 25\nadvance 100\nawait-work\npicture-save field {picture}\n"
    write(steps, "sim\ngpu-surface field 640 360\n" + "advance 32\nawait-work\n" * 100 + turn * 1500)
    env = {
        **os.environ,
        "BOINK_DEV_LINK": link,
        "BOINK_GPU_LIB": os.path.join(HOST, "libboink_gpu.so"),
        "BOINK_WGPU_LIB": os.path.join(HOST, "libwgpu_native.so"),
        "BOINK_MEDIA_LIB": os.path.join(ROOT, "zig-out/media", os.uname().machine + "-linux", "libboink_media.so"),
        "VK_ICD_FILENAMES": os.environ.get("VK_ICD_FILENAMES", "/usr/share/vulkan/icd.d/lvp_icd.json"),
    }
    env.pop("DISPLAY", None)
    env.pop("WAYLAND_DISPLAY", None)
    with open(log, "w") as out:
        dev = subprocess.Popen([boink, "dev", "--roc=" + roc, "--max-seconds=600", os.path.join(WORK, "dvui.roc"), "--", "--script", steps], cwd=ROOT, env=env, stdout=out, stderr=out, start_new_session=True)

    def status():
        found = re.findall(r"(\w+) fault=(.*?) steps=(\d+) x=\S+ middle=(\S+) west=(\S+) house=(\S+) pond=(\S+)", read(log))
        return found[-1] if found else ("", "", "0", "", "", "", "")

    def until(probe, seconds):
        end = time.time() + seconds
        while time.time() < end and dev.poll() is None:
            if probe():
                return True
            time.sleep(0.05)
        return False

    # The RGB at a place of the picture, when it is complete.
    def colour(u, v):
        try:
            with open(picture, "rb") as f:
                data = f.read()
            head = re.match(rb"P6\s+(\d+)\s+(\d+)\s+255\s", data)
            w, h = int(head[1]), int(head[2])
            if len(data) - head.end() != w * h * 3:
                return None
            at = head.end() + (int(h * v) * w + int(w * u)) * 3
            return tuple(data[at : at + 3])
        except (OSError, TypeError):
            return None

    def middle():
        return colour(0.5, 0.5)

    # The pond of field.mjs.
    def water():
        return colour(0.134, 0.803)

    def dark():
        p = middle()
        return p and 60 < sum(p) < 300

    def bright():
        p = middle()
        return p and sum(p) >= 300

    def starts():
        return len(re.findall(r"build \d+ (?:ok|failed) in", read(log)))

    try:
        check(until(lambda: status()[3] == "60/60/60" and dark(), 500), f"the wood is in the middle: {status()} {middle()}")
        builds, start, deep = starts(), middle(), water()
        saved = time.time()
        write(source, first.replace(WOOD, AWAY))
        check(until(lambda: status()[3] == "100/100/100" and bright(), 60), f"the wood goes away: {status()} {middle()}")
        print(f"field dvui: {1000 * (time.time() - saved):.0f} ms from the save to the saved picture, {re.findall(r'values with no build in (.*)', read(log))[-1:]} of it in boink dev")
        write(source, first.replace(WOOD, CROSSED))
        check(until(lambda: re.search(r"^Field\.rocl:9: .*crosses itself", read(log), re.M) and "error shown" in read(log), 60) and status()[3] == "100/100/100", f"a wrong outline: {status()}")
        write(source, first)
        check(until(lambda: status()[1] == "" and status()[3] == "60/60/60" and middle() == start, 60), f"the wood comes back: {status()} {middle()}")
        write(source, first.replace("depth: 3", "depth: 0.6"))
        shallow = until(lambda: status()[6] == "60/40" and water() and sum(map(abs, (a - b for a, b in zip(water(), deep)))) > 12, 60)
        check(status()[6] == "60/40" and shallow, f"another depth: {status()} {deep} {water()}")
        check(starts() == builds and int(status()[2]) > 0, "no build")
    finally:
        os.killpg(dev.pid, signal.SIGTERM)
        dev.wait()
    if fails:
        print(read(log)[-6000:])
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
