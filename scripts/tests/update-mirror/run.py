"""Offline Sparkle signed fixture. Run python3 scripts/tests/update-mirror/run.py after swift build."""
from pathlib import Path
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from tempfile import TemporaryDirectory
import subprocess
import base64
import secrets
import threading
import time

HERE = Path(__file__).resolve().parent
SIGN = HERE.parents[2] / ".build/artifacts/sparkle/Sparkle/bin/sign_update"
# g/m = signed feeds, G/M = user-approved packages. Exact sequences also check no extra traffic.
CASES = {
    "healthy": ("github", "gG"), "same": ("current", "g"), "disabled": ("disabled", ""),
    "manual": ("github", "gG"), "checkOnly": ("available", "g"), "declined": ("disabled", "g"),
    "feed404": ("mirror", "gmM"), "timeout": ("mirror", "gmM"), "bothDown": ("bothDown", "gm"),
    "empty": ("notPublished", "gm"), "missingZip": ("mirror", "gGmM"), "shortZip": ("mirror", "gGmM"),
    "bothZipDown": ("bothDown", "gGmM"), "badFeed": ("security", "g"),
    "badZip": ("security", "gG"), "badMirror": ("security", "gm"),
    "stale": ("stale", "gGm"), "changed": ("changedRelease", "gGm"),
    "conflict": ("security", "gGm"), "recovery": ("mirror", "gmM"), "overlap": ("github", "gG"),
}

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        _, case, source, path = self.path.split("/")
        code = source[0] if path == "appcast.xml" else source[0].upper()
        self.server.calls[case] += code
        if code == "g" and case in ("timeout", "overlap"):
            time.sleep(1 if case == "timeout" else 0.25)
        if ((code == "g" and case in ("feed404", "empty", "badMirror", "bothDown")) or
                (code == "m" and case == "bothDown") or
                (code == "G" and case in ("missingZip", "stale", "changed", "conflict", "bothZipDown")) or
                (code == "M" and case == "bothZipDown")):
            self.send_error(404)
            return
        data = self.server.objects[case, code]
        if code == "G" and case == "shortZip":
            data = data[:-3]
        if (case, code) in (("badZip", "G"), ("badFeed", "g"), ("badMirror", "m")):
            data = b"X" + data[1:]
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        try:
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            pass

def run(directory, server):
    key = directory / "fixture.key"
    key.write_bytes(base64.b64encode(secrets.token_bytes(32)))
    def sign(path, *extra):
        return subprocess.check_output([SIGN, "-f", key, *extra, path], text=True).strip()
    binary = directory / "runner"
    subprocess.run(["swiftc", "-swift-version", "6", *HERE.glob("*.swift"), "-o", binary], check=True)
    server.calls = dict.fromkeys(CASES, "")
    server.objects = {}
    for case in CASES:
        for source in ("github", "mirror"):
            code = source[0]
            build = 10 if case == "same" else 11
            if code == "m":
                build = {"stale": 10, "changed": 12, "recovery": 12}.get(case, build)
            payload = b"PK-test-data-only-" + str(build).encode()
            if case == "conflict" and code == "m":
                payload = b"ZZ" + payload[2:]
            archive = directory / "update.zip"
            archive.write_bytes(payload)
            server.objects[case, code.upper()] = payload
            url = f"http://127.0.0.1:{server.server_port}/{case}/{source}/update.zip"
            item = (f'<item><sparkle:version>{build}</sparkle:version>'
                    f'<enclosure url="{url}" type="application/octet-stream" {sign(archive)}/></item>')
            if case == "empty" and code == "m":
                item = ""
            feed = directory / "appcast.xml"
            feed.write_text('<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">'
                            f'<channel><title>Fixture</title>{item}</channel></rss>')
            sign(feed)
            server.objects[case, code] = feed.read_bytes()
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        output = subprocess.check_output([binary, str(server.server_port), SIGN, directory, *CASES],
                                         text=True, timeout=45)
    finally:
        server.shutdown()
    actual = dict(line.split(" ", 1) for line in output.splitlines())
    failed = []
    for case, expected in CASES.items():
        result = (actual.get(case), server.calls[case])
        if result != expected:
            failed.append((case, expected, result))
        print(case, result)
    if failed:
        raise SystemExit(str(failed))
    print(f"PASS: {len(CASES)} cases, ephemeral keys, no installation")

if __name__ == "__main__":
    with TemporaryDirectory() as tmp, ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        run(Path(tmp), server)
