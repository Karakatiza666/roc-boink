#!/usr/bin/env python3
"""xcrun, codesign and plutil of the release-ios.sh self-test (run through a link of each name). Each call is one JSON line in
$FAKE_LOG. swiftc --version prints $FAKE_SWIFT; a link writes its -o file and keeps the app archive as $FAKE_LOG.SDK.a; actool
writes Assets.car and the partial Info.plist; clang -c writes its -o file."""
import json, os, plistlib, shutil, sys

tool, args = os.path.basename(sys.argv[0]), sys.argv[1:]
log = os.environ["FAKE_LOG"]
with open(log, "a") as f:
    f.write(json.dumps([tool] + args) + "\n")
if tool != "xcrun":
    sys.exit(0)
sdk = ""
if args[0] == "--sdk":
    sdk, args = args[1], args[2:]
if args[:2] == ["swiftc", "--version"]:
    print(f"swift-driver version: 1.127 Apple Swift version {os.environ['FAKE_SWIFT']} (swiftlang)\nTarget: arm64-apple-macosx26.0")
elif args[0] == "swiftc":
    shutil.copyfile(next(a for a in args if a.endswith("/app.a")), f"{log}.{sdk}.a")
    with open(args[args.index("-o") + 1], "wb") as f:
        f.write(b"linked")
elif args[0] == "clang":
    with open(args[args.index("-o") + 1], "wb") as f:
        f.write(b"object")
elif args[0] == "actool":
    if not os.path.isfile(os.path.join(args[1], "AppIcon.appiconset", "Contents.json")):
        sys.exit(f"fake actool: no app icon in {args[1]}")
    with open(os.path.join(args[args.index("--compile") + 1], "Assets.car"), "wb") as f:
        f.write(b"car")
    with open(args[args.index("--output-partial-info-plist") + 1], "wb") as f:
        plistlib.dump({"CFBundleIcons": {"CFBundlePrimaryIcon": {"CFBundleIconName": "AppIcon"}}}, f)
else:
    sys.exit(f"fake xcrun: unknown call {args}")
