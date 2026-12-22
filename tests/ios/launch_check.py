#!/usr/bin/env python3
"""The launch screen and the icon of the iOS app, without Xcode (LG3).

  launch_check.py [HOST_DIR]    HOST_DIR defaults to platforms/ios/host: its Replay/Info.plist, Live/Info.plist and Assets.xcassets

Checks: Info.plist parses; UILaunchScreen names UIImageName and UIColorName; CFBundleIconName is AppIcon;
Assets.xcassets has the image set, the colour set and the app icon set that those names point to; every
file named in a Contents.json exists and is a PNG of the size its scale says (LaunchLogo 128 pt, icon 1024 px);
no two Swift files of one module (Core+Render+Live, Core+Render+Replay) have the same name;
no @_cdecl symbol is declared twice in one module.
Exit 1 with a message for each problem."""
import json, os, plistlib, re, struct, sys

def png_size(path):
    with open(path, "rb") as f:
        h = f.read(24)
    if h[:8] != b"\x89PNG\r\n\x1a\n":
        return None
    return struct.unpack(">II", h[16:24])

def main():
    app = sys.argv[1] if len(sys.argv) > 1 else "platforms/ios/host"
    bad = []
    for name in ("Replay/Info.plist", "Live/Info.plist"):
        plist = plistlib.load(open(os.path.join(app, name), "rb"))
        launch = plist.get("UILaunchScreen")
        if not isinstance(launch, dict) or launch.get("UIImageName") != "LaunchLogo" or launch.get("UIColorName") != "LaunchBackground":
            bad.append(f"{name}: UILaunchScreen is {launch!r}, not UIImageName LaunchLogo and UIColorName LaunchBackground")
        if plist.get("CFBundleIconName") != "AppIcon":
            bad.append(f"{name}: CFBundleIconName is not AppIcon")
    cat = os.path.join(app, "Assets.xcassets")
    def contents(name):
        p = os.path.join(cat, name, "Contents.json")
        try:
            return json.load(open(p)), os.path.dirname(p)
        except (OSError, ValueError) as e:
            bad.append(f"{name}/Contents.json: {e}")
            return {}, os.path.dirname(p)
    for name, scale in (("LaunchLogo.imageset", None), ("AppIcon.appiconset", None)):
        c, d = contents(name)
        images = c.get("images", [])
        if not images:
            bad.append(f"{name}: no images")
        for im in images:
            f = im.get("filename")
            if not f or not os.path.isfile(os.path.join(d, f)):
                bad.append(f"{name}: file {f!r} is missing")
                continue
            got = png_size(os.path.join(d, f))
            if name == "AppIcon.appiconset":
                want = (1024, 1024)
            else:
                k = int(im.get("scale", "1x")[0])
                want = (128 * k, 128 * k)
            if got != want:
                bad.append(f"{name}/{f}: {got}, want {want}")
        if name == "LaunchLogo.imageset" and sorted(im.get("scale") for im in images) != ["1x", "2x", "3x"]:
            bad.append("LaunchLogo.imageset: scales are not 1x, 2x, 3x")
    c, _ = contents("LaunchBackground.colorset")
    if not c.get("colors"):
        bad.append("LaunchBackground.colorset: no colour")
    # swiftc refuses two files of one name in one module: the live app is Core+Render+Live, the replay app Core+Render+Replay.
    for mod in (("Core", "Render", "Live"), ("Core", "Render", "Replay")):
        seen, syms = {}, {}
        for d in mod:
            for f in sorted(os.listdir(os.path.join(app, d))):
                if f.endswith(".swift"):
                    if f in seen:
                        bad.append(f"{d}/{f} and {seen[f]}/{f}: one file name twice in the module {'+'.join(mod)}")
                    seen[f] = d
                    # swiftc also refuses one @_cdecl symbol in two files of a module.
                    for sym in re.findall(r'@_cdecl\("([^"]+)"\)', open(os.path.join(app, d, f)).read()):
                        if sym in syms:
                            bad.append(f"{d}/{f} and {syms[sym]}: @_cdecl {sym} twice in the module {'+'.join(mod)}")
                        syms.setdefault(sym, f"{d}/{f}")
    for b in bad:
        print("launch_check.py:", b, file=sys.stderr)
    sys.exit(1 if bad else 0)

main()
