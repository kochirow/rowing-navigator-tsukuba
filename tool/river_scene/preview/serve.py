"""Serve the Flutter Web release locally with isolated web workers."""
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

DIRECTORY = Path(__file__).resolve().parent / "build" / "web"


class Viewer(SimpleHTTPRequestHandler):
    extensions_map = {
        **SimpleHTTPRequestHandler.extensions_map,
        ".wasm": "application/wasm",
        ".glb": "model/gltf-binary",
    }

    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(DIRECTORY), **kwargs)

    def end_headers(self):
        self.send_header("Cross-Origin-Opener-Policy", "same-origin")
        self.send_header("Cross-Origin-Embedder-Policy", "require-corp")
        super().end_headers()


if __name__ == "__main__":
    if not (DIRECTORY / "index.html").is_file():
        raise SystemExit("Run flutter build web first")
    with ThreadingHTTPServer(("127.0.0.1", 51729), Viewer) as server:
        print("http://127.0.0.1:51729/", flush=True)
        server.serve_forever()
