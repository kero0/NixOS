"""Receive failed-unit triage jobs from nasy and spool them for Oracle bots."""

import json
import logging
import os
import re
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

log = logging.getLogger("oracle-triage-receiver")

BIND = os.environ.get("TRIAGE_BIND", "10.5.10.150")
PORT = int(os.environ.get("TRIAGE_PORT", "8025"))
SPOOL_DIR = Path(os.environ.get("TRIAGE_SPOOL_DIR", "/var/lib/oracle-triage"))
MAX_BODY = 256 * 1024
SAFE_LABEL = re.compile(r"^[A-Za-z0-9._:@-]{1,200}$")
ROOM_WAIT_TIMEOUT = float(os.environ.get("TRIAGE_ROOM_WAIT_TIMEOUT", "10"))


def wait_for_room(job_path: Path, timeout: float = ROOM_WAIT_TIMEOUT) -> str | None:
    reply = job_path.with_suffix(".room")
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if reply.exists():
            try:
                data = json.loads(reply.read_text(encoding="utf-8"))
                reply.unlink(missing_ok=True)
                room_id = str(data.get("room_id") or "").strip()
                if room_id:
                    return room_id
            except (OSError, json.JSONDecodeError):
                pass
        time.sleep(0.25)
    return None


def spool_job(payload: dict) -> tuple[str, Path]:
    target = payload.get("target")
    if target not in ("remote", "local"):
        raise ValueError("target must be 'remote' or 'local'")

    host = str(payload.get("host") or "").strip()
    unit = str(payload.get("unit") or "").strip()
    if not SAFE_LABEL.fullmatch(host) or not SAFE_LABEL.fullmatch(unit):
        raise ValueError("invalid host or unit")

    job_id = f"{int(time.time())}-{uuid.uuid4().hex[:8]}"
    job = {
        "id": job_id,
        "target": target,
        "host": host,
        "unit": unit,
        "note": str(payload.get("note") or "")[:4000],
        "systemd_logs": str(payload.get("systemd_logs") or "")[:40000],
        "unit_logs": str(payload.get("unit_logs") or "")[:80000],
        "grafana_url": str(payload.get("grafana_url") or "")[:1000],
        "created_at": time.time(),
    }

    dest_dir = SPOOL_DIR / target
    tmp = dest_dir / f".{job_id}.tmp"
    final = dest_dir / f"{job_id}.json"
    tmp.write_text(json.dumps(job), encoding="utf-8")
    os.chmod(tmp, 0o660)
    tmp.replace(final)
    return job_id, final


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt: str, *args) -> None:
        log.info("%s - " + fmt, self.address_string(), *args)

    def _send(self, code: int, body: dict) -> None:
        data = json.dumps(body).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self) -> None:
        if self.path == "/healthz":
            self._send(200, {"ok": True})
            return
        self._send(404, {"error": "not found"})

    def do_POST(self) -> None:
        if self.path != "/triage":
            self._send(404, {"error": "not found"})
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            self._send(400, {"error": "invalid content-length"})
            return
        if length <= 0 or length > MAX_BODY:
            self._send(413, {"error": "payload too large or empty"})
            return
        try:
            payload = json.loads(self.rfile.read(length).decode("utf-8"))
            if not isinstance(payload, dict):
                raise ValueError("expected JSON object")
            job_id, job_path = spool_job(payload)
        except (UnicodeDecodeError, json.JSONDecodeError, ValueError) as exc:
            self._send(400, {"error": str(exc)})
            return
        except OSError as exc:
            log.exception("Failed to spool triage job")
            self._send(500, {"error": str(exc)})
            return
        log.info("Spooled triage job %s for %s/%s -> %s", job_id, payload.get("host"), payload.get("unit"), payload.get("target"))
        room_id = wait_for_room(job_path)
        if room_id:
            self._send(200, {"ok": True, "id": job_id, "room_id": room_id})
        else:
            self._send(202, {"ok": True, "id": job_id})


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(name)s: %(message)s")
    server = ThreadingHTTPServer((BIND, PORT), Handler)
    log.info("Listening on %s:%d (spool=%s)", BIND, PORT, SPOOL_DIR)
    server.serve_forever()


if __name__ == "__main__":
    main()
