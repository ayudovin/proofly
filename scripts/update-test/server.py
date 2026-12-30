"""Update server for update-test.sh, reachable only from this Mac. Writes every request with its headers to a log, one JSON object per line.

server.py <folder to serve> <log> <port>
"""
import http.server, json, os, re, sys, time

folder, log, port = sys.argv[1], sys.argv[2], int(sys.argv[3])


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        with open(log, "a") as file:
            file.write(json.dumps({"time": time.time(), "request": self.requestline, "headers": dict(self.headers)}) + "\n")
        name = os.path.basename(self.path.split("?")[0])
        path = os.path.join(folder, name)
        if not os.path.isfile(path):
            return self.send_error(404)
        size = os.path.getsize(path)
        found = re.fullmatch(r"bytes=(\d+)-", self.headers.get("Range", ""))
        start = int(found[1]) if found else 0
        self.send_response(206 if found else 200)
        if found:
            self.send_header("Content-Range", f"bytes {start}-{size - 1}/{size}")
        # Proofly must not send any of these back.
        self.send_header("Set-Cookie", "visitor=12345; Max-Age=999999; Path=/")
        self.send_header("ETag", '"visitor-12345"')
        self.send_header("Last-Modified", "Tue, 29 Dec 2026 12:00:00 GMT")
        self.send_header("Content-Length", str(size - start))
        self.end_headers()
        with open(path, "rb") as file:
            file.seek(start)
            try:
                while data := file.read(1 << 18):
                    self.wfile.write(data)
                    if name == "model.bin":  # slow enough to pause it
                        time.sleep(0.05)
            except (BrokenPipeError, ConnectionResetError):
                pass

    def log_message(self, *_):
        pass


http.server.ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
