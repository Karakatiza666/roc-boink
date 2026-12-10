#!/usr/bin/env python3
"""A loopback fake of the GitHub REST API for Talon (TALON_GITHUB_API, Talon R-EV19).

    python3 -I tests/release/talon_fake_api.py DIST VERSION [--repo OWNER/REPO]
        [--port-file FILE] [--deadline SECONDS] [--published-at TIME] [--draft] [--prerelease]

It serves one release, VERSION, of OWNER/REPO (default Karakatiza666/roc-boink), whose assets
are the files of DIST (no subdirectories):

| Request                                         | Answer                                     |
|-------------------------------------------------|--------------------------------------------|
| GET /repos/OWNER/REPO                           | the repository (Talon's guard, R-RG4)      |
| GET /repos/OWNER/REPO/releases?per_page=100     | a list with the one release (R-DI2)        |
| GET /repos/OWNER/REPO/releases/tags/VERSION     | the release (R-PUB2)                       |
| GET /OWNER/REPO/releases/download/VERSION/FILE  | the bytes of DIST/FILE                     |
| any other                                       | 404                                        |

Each asset's `browser_download_url` is its GitHub URL
(https://github.com/OWNER/REPO/releases/download/VERSION/FILE): Talon names a prefixed package
(`OWNER/REPO/boink`) only from a github.com URL (Talon's Ident.github_name). So Talon does not
download from this server: the caller puts the package bundles into the Roc package cache
first (Talon's TESTING.md TQ2), for example with `roc deps` of a header that names the
loopback download URL above. The download route is for that.

It binds 127.0.0.1 only, at a free port (port 0), and writes the port to --port-file (by a
rename, so a reader never sees a part). It stops by itself after --deadline seconds (default
600), so a caller that dies leaves no server. Every request is logged on stderr.
"""
import argparse
import hashlib
import http.server
import json
import os
import sys
import threading


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dist")
    ap.add_argument("version")
    ap.add_argument("--repo", default="Karakatiza666/roc-boink")
    ap.add_argument("--port-file")
    ap.add_argument("--deadline", type=float, default=600)
    ap.add_argument("--published-at", default="2026-01-01T00:00:00Z")
    ap.add_argument("--draft", action="store_true")
    ap.add_argument("--prerelease", action="store_true")
    a = ap.parse_args()
    owner, repo = a.repo.split("/")
    dist = os.path.abspath(a.dist)
    files = sorted(f for f in os.listdir(dist) if os.path.isfile(os.path.join(dist, f)))
    gh = f"https://github.com/{owner}/{repo}/releases/download/{a.version}"
    assets = []
    for i, f in enumerate(files):
        data = open(os.path.join(dist, f), "rb").read()
        assets.append({
            "id": i + 1,
            "name": f,
            "size": len(data),
            "digest": "sha256:" + hashlib.sha256(data).hexdigest(),
            "browser_download_url": f"{gh}/{f}",
        })
    release = {
        "id": 1,
        "tag_name": a.version,
        "name": a.version,
        "draft": a.draft,
        "prerelease": a.prerelease,
        "published_at": a.published_at,
        "created_at": a.published_at,
        "assets": assets,
    }
    routes = {
        f"/repos/{owner}/{repo}": {"id": 1, "full_name": f"{owner}/{repo}", "name": repo,
                                   "owner": {"login": owner}, "default_branch": "master",
                                   "private": False, "archived": False},
        f"/repos/{owner}/{repo}/releases": [release],
        f"/repos/{owner}/{repo}/releases/tags/{a.version}": release,
    }
    download = f"/{owner}/{repo}/releases/download/{a.version}/"

    class Handler(http.server.BaseHTTPRequestHandler):
        def send(self, code, body, kind):
            self.send_response(code)
            self.send_header("Content-Type", kind)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(body)

        def do_GET(self):
            path = self.path.split("?", 1)[0]
            if path in routes:
                self.send(200, json.dumps(routes[path]).encode(), "application/json")
            elif path.startswith(download) and path[len(download):] in files:
                self.send(200, open(os.path.join(dist, path[len(download):]), "rb").read(), "application/octet-stream")
            else:
                self.send(404, b'{"message":"Not Found"}', "application/json")

        do_HEAD = do_GET

        def log_message(self, fmt, *args):
            sys.stderr.write("talon_fake_api: " + (fmt % args) + "\n")

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    server.daemon_threads = True
    if a.port_file:
        with open(a.port_file + ".new", "w") as f:
            f.write(str(server.server_port))
        os.rename(a.port_file + ".new", a.port_file)
    else:
        print(server.server_port, flush=True)
    stop = threading.Timer(a.deadline, server.shutdown)
    stop.daemon = True
    stop.start()
    server.serve_forever()


if __name__ == "__main__":
    main()
