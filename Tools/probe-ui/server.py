#!/usr/bin/env python3
"""Probe Lab: a local web UI that runs `momentum-probe listen`, walks you through a plan of
actions, and logs your "Done" clicks next to the frames the headphones send.

    python3 Tools/probe-ui/server.py        # then open http://127.0.0.1:8765

Stdlib only. Sessions are saved to probe-logs/session-*.jsonl (one JSON event per line).
"""
import json
import queue
import re
import signal
import subprocess
import threading
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
UI_DIR = Path(__file__).resolve().parent
PLANS_DIR = UI_DIR / "plans"
LOG_DIR = ROOT / "probe-logs"
PROBE = ROOT / ".build" / "debug" / "momentum-probe"
HOST, PORT = "127.0.0.1", 8765

# Only these may be sent (value = max payload bytes). Never add guessed IDs: some reset the headset.
ALLOWED_SENDS = {
    "0603": 0,  # battery
    "0401": 0,  # on-head
    "1805": 0,  # transparency on/off
    "1A01": 0,  # M4 combined noise control
    "1A03": 0,  # transparency level
    "1A05": 0,  # ANC on/off
    "1804": 1,  # transparency [0/1]
    "1A02": 1,  # transparency level [0..100]
    "1A04": 1,  # ANC [0/1]
    "1A00": 2,  # combined [mode 1-3, state 0-2]
}

# "12:15:40.327 << 0495:1A83 notification  [64]"
FRAME_RE = re.compile(
    r"^(?P<t>\d\d:\d\d:\d\d\.\d{3}) (?P<dir><<|>>) (?P<vendor>[0-9A-F]{4}):(?P<cmd>[0-9A-F]{4}) "
    r"(?P<kind>\w+)(?:\s+\[(?P<payload>[0-9A-F ]*)\])?$"
)


def now() -> str:
    return datetime.now().strftime("%H:%M:%S.%f")[:-3]


class Session:
    """One probe subprocess plus its log file. Broadcasts events to every SSE client."""

    def __init__(self):
        self.lock = threading.Lock()
        self.proc = None
        self.log = None
        self.log_path = None
        self.history = []  # events of the current session, replayed to late SSE clients
        self.clients = []

    def emit(self, event: dict):
        event.setdefault("t", now())
        with self.lock:
            self.history.append(event)
            if self.log:
                self.log.write(json.dumps(event) + "\n")
                self.log.flush()
            elif self.log_path and event["type"] == "mark":
                with open(self.log_path, "a") as f:
                    f.write(json.dumps(event) + "\n")
            for q in list(self.clients):
                q.put(event)

    def subscribe(self):
        q = queue.Queue()
        with self.lock:
            for e in self.history:
                q.put(e)
            q.put({"type": "replay-end"})
            self.clients.append(q)
        return q

    def unsubscribe(self, q):
        with self.lock:
            if q in self.clients:
                self.clients.remove(q)

    @property
    def running(self):
        return self.proc is not None and self.proc.poll() is None

    def start(self, plan_name: str, features: str):
        if self.running:
            return False, "already running"
        if not PROBE.exists():
            return False, f"{PROBE} not found; run `swift build` first"
        LOG_DIR.mkdir(exist_ok=True)
        stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
        with self.lock:
            self.history = []
            self.log_path = LOG_DIR / f"session-{stamp}-{plan_name}.jsonl"
            self.log = open(self.log_path, "w")
        self.emit({"type": "session", "state": "starting", "plan": plan_name, "log": str(self.log_path.relative_to(ROOT))})
        self.proc = subprocess.Popen(
            [str(PROBE), "session", "--seconds", "3600", "--features", features],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1, cwd=ROOT,
        )
        threading.Thread(target=self._pump, args=(self.proc,), daemon=True).start()
        return True, str(self.log_path.relative_to(ROOT))

    def _pump(self, proc):
        for line in proc.stdout:
            line = line.rstrip("\n")
            if not line.strip():
                continue
            m = FRAME_RE.match(line)
            if m:
                self.emit({
                    "type": "frame", "t": m["t"], "dir": "rx" if m["dir"] == "<<" else "tx",
                    "vendor": m["vendor"], "cmd": m["cmd"], "kind": m["kind"],
                    "payload": (m["payload"] or "").strip(),
                })
            elif " !! " in line:
                self.emit({"type": "probe", "line": line.split(" !! ", 1)[1]})
            elif " raw  " in line:
                t, _, raw = line.partition(" ")
                self.emit({"type": "raw", "t": t, "line": raw})
            else:
                self.emit({"type": "probe", "line": line})
                if line.startswith("Listening for"):
                    self.emit({"type": "session", "state": "listening"})
        code = proc.wait()
        self.emit({"type": "session", "state": "stopped", "exit": code})
        with self.lock:
            if self.log:
                self.log.close()
                self.log = None

    def send(self, cmd: str, payload: str):
        cmd = cmd.upper().replace(" ", "")
        payload = payload.upper().replace(" ", "")
        if cmd not in ALLOWED_SENDS:
            return False, f"{cmd} is not on the allowlist"
        if not re.fullmatch(r"([0-9A-F]{2})*", payload) or len(payload) // 2 > ALLOWED_SENDS[cmd]:
            return False, f"bad payload for {cmd}: {payload!r}"
        if not self.running:
            return False, "no session running"
        self.proc.stdin.write(f"send 0495 {cmd} {payload}\n")
        self.proc.stdin.flush()
        return True, "sent"

    def stop(self):
        if self.running:
            self.proc.send_signal(signal.SIGINT)
            try:
                self.proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                self.proc.kill()


SESSION = Session()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def _json(self, obj, status=200):
        body = json.dumps(obj).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _body(self):
        n = int(self.headers.get("Content-Length") or 0)
        return json.loads(self.rfile.read(n) or b"{}")

    def do_GET(self):
        if self.path in ("/", "/index.html"):
            body = (UI_DIR / "index.html").read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        elif self.path == "/plans":
            plans = []
            for p in sorted(PLANS_DIR.glob("*.json")):
                try:
                    plan = json.loads(p.read_text())
                    plan["id"] = p.stem
                    plans.append(plan)
                except json.JSONDecodeError as e:
                    plans.append({"id": p.stem, "title": f"{p.name} (invalid JSON: {e})", "steps": []})
            self._json({"plans": plans, "running": SESSION.running})
        elif self.path == "/events":
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Cache-Control", "no-cache")
            self.end_headers()
            q = SESSION.subscribe()
            try:
                while True:
                    try:
                        e = q.get(timeout=15)
                        self.wfile.write(f"data: {json.dumps(e)}\n\n".encode())
                    except queue.Empty:
                        self.wfile.write(b": ping\n\n")
                    self.wfile.flush()
            except (BrokenPipeError, ConnectionResetError):
                pass
            finally:
                SESSION.unsubscribe(q)
        else:
            self.send_error(404)

    def do_POST(self):
        data = self._body()
        if self.path == "/start":
            ok, info = SESSION.start(data.get("plan", "adhoc"), data.get("features", "2,3,4,8,12,13"))
            self._json({"ok": ok, "info": info}, 200 if ok else 409)
        elif self.path == "/send":
            ok, info = SESSION.send(str(data.get("cmd", "")), str(data.get("payload", "")))
            if not ok:
                SESSION.emit({"type": "probe", "line": f"refused send: {info}"})
            self._json({"ok": ok, "info": info}, 200 if ok else 400)
        elif self.path == "/stop":
            SESSION.stop()
            self._json({"ok": True})
        elif self.path == "/mark":
            SESSION.emit({"type": "mark", **{k: data[k] for k in ("action", "step", "text") if k in data}})
            self._json({"ok": True})
        else:
            self.send_error(404)


if __name__ == "__main__":
    server = ThreadingHTTPServer((HOST, PORT), Handler)
    server.daemon_threads = True
    print(f"Probe Lab on http://{HOST}:{PORT}  (Ctrl-C to quit)", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        SESSION.stop()
