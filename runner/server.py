"""Small bounded process adapter, shared by Python and native Rust modules."""
from http.server import BaseHTTPRequestHandler, HTTPServer
import hmac, json, os, resource, subprocess, tempfile, signal, sys
signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))

COMMAND = ["python3", "/module/main.py"] if os.environ["MODULE_LANGUAGE"] == "python" else ["/module/reprint-module"]
TOKEN = os.environ.pop("REPRINT_WORKER_TOKEN")

def limits():
    resource.setrlimit(resource.RLIMIT_CPU, (4, 4))
    resource.setrlimit(resource.RLIMIT_FSIZE, (65536, 65536))
    resource.setrlimit(resource.RLIMIT_AS, (256 * 1024**2, 256 * 1024**2))

def compile_limits():
    resource.setrlimit(resource.RLIMIT_CPU, (30, 30))
    resource.setrlimit(resource.RLIMIT_FSIZE, (32 * 1024**2, 32 * 1024**2))
    # Linker reserves large virtual address space; the cgroup memory limit caps physical use.
    resource.setrlimit(resource.RLIMIT_AS, (4096 * 1024**2, 4096 * 1024**2))

def clip(data):
    return data.decode(errors="replace")[:16384]

class Handler(BaseHTTPRequestHandler):
    def setup(self):
        super().setup()
        self.connection.settimeout(10)
    def reply(self, code, body):
        data = json.dumps(body, allow_nan=False).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def do_GET(self):
        self.reply(200 if self.path == "/health" else 404, {"status": "ok"})
    def do_POST(self):
        if not hmac.compare_digest(self.headers.get("Authorization", ""), "Bearer " + TOKEN):
            return self.reply(401, {"error": "Unauthorized"})
        if self.path not in ("/execute", "/rust"):
            return self.reply(404, {"error": "Not found"})
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if not 0 < length <= 65536:
                return self.reply(413, {"error": "Invalid request size"})
            payload = self.rfile.read(length)
            request = json.loads(payload)
            if request.get("version") != 1:
                return self.reply(422, {"error": "Unsupported protocol"})
            if self.path == "/rust":
                return self.rust(request)
            with tempfile.TemporaryFile() as output, tempfile.TemporaryFile() as errors:
                proc = subprocess.run(COMMAND, input=payload, stdout=output, stderr=errors, timeout=5,
                    env={"PATH": "/usr/local/bin:/usr/bin:/bin", "PYTHONDONTWRITEBYTECODE": "1"},
                    cwd="/tmp", preexec_fn=limits)
                if proc.returncode:
                    return self.reply(422, {"error": "Module failed"})
                output.seek(0)
                result = json.loads(output.read(65537))
                if result.get("version") != 1 or not isinstance(result.get("output"), dict):
                    return self.reply(422, {"error": "Invalid module response"})
                self.reply(200, result)
        except subprocess.TimeoutExpired:
            self.reply(504, {"error": "Module timed out"})
        except (ValueError, KeyError, TypeError, AttributeError):
            self.reply(422, {"error": "Invalid request or output"})
    def rust(self, request):
        source = request.get("input", {}).get("source")
        if not isinstance(source, str) or not 0 < len(source.encode()) <= 65536:
            return self.reply(422, {"error": "Invalid source"})
        with tempfile.TemporaryDirectory(dir="/tmp") as work:
            src, binary = work + "/main.rs", work + "/main"
            with open(src, "w") as f:
                f.write(source)
            env = {"PATH": "/usr/local/cargo/bin:/usr/local/bin:/usr/bin:/bin",
                   "RUSTUP_HOME": "/usr/local/rustup", "CARGO_HOME": "/usr/local/cargo",
                   "TMPDIR": work, "HOME": work}
            try:
                cc = subprocess.run(
                    ["rustc", "--edition", "2021", "-C", "codegen-units=1", "-o", binary, src],
                    capture_output=True, timeout=30, env=env, cwd=work, preexec_fn=compile_limits)
            except subprocess.TimeoutExpired:
                return self.reply(200, {"version": 1, "output": {"status": "compile_error", "stdout": "", "stderr": "Compilation timed out (30 s)", "exit_code": -1}})
            if cc.returncode:
                return self.reply(200, {"version": 1, "output": {"status": "compile_error", "stdout": "", "stderr": clip(cc.stderr), "exit_code": cc.returncode}})
            try:
                proc = subprocess.run([binary], input=b"", capture_output=True, timeout=5,
                    env={"PATH": "/usr/bin:/bin"}, cwd=work, preexec_fn=limits)
            except subprocess.TimeoutExpired:
                return self.reply(200, {"version": 1, "output": {"status": "runtime_error", "stdout": "", "stderr": "Execution timed out (5 s)", "exit_code": -1}})
            status = "ok" if proc.returncode == 0 else "runtime_error"
            return self.reply(200, {"version": 1, "output": {"status": status, "stdout": clip(proc.stdout), "stderr": clip(proc.stderr), "exit_code": proc.returncode}})

    def log_message(self, fmt, *args):
        print(fmt % args, flush=True)

HTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
