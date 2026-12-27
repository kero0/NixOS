"""Grafana -> Oracle failure triage bridge on nasy (fetches Loki logs and forwards to oracle)."""

import datetime
import html
import json
import logging
import os
import re
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

log = logging.getLogger("grafana-oracle-triage")

BIND = os.environ.get("TRIAGE_BIND", "127.0.0.1")
PORT = int(os.environ.get("TRIAGE_PORT", "6114"))
LOKI_URL = os.environ.get("LOKI_URL", "http://127.0.0.1:3030").rstrip("/")
ORACLE_URL = os.environ.get("ORACLE_TRIAGE_URL", "http://oracle.localdomain:8025").rstrip("/")
GRAFANA_URL = os.environ.get("GRAFANA_URL", "").rstrip("/")
ELEMENT_URL = os.environ.get("ELEMENT_URL", "https://app.element.io").rstrip("/")
SAFE_LABEL = re.compile(r"^[A-Za-z0-9._:@-]{1,200}$")


def _parse_time_ns(raw: str | None, default_ns: int) -> int:
    if not raw:
        return default_ns
    raw = raw.strip()
    if raw.isdigit():
        val = int(raw)
        # Grafana $__from/$__to are epoch milliseconds
        if val < 10**11:
            return val * 1_000_000_000
        if val < 10**14:
            return val * 1_000_000
        return val
    return default_ns


def _escape_logql_string(value: str) -> str:
    return value.replace("\\", "\\\\").replace('"', '\\"')


def query_loki(expr: str, start_ns: int, end_ns: int, limit: int) -> str:
    params = urllib.parse.urlencode(
        {
            "query": expr,
            "start": str(start_ns),
            "end": str(end_ns),
            "limit": str(limit),
            "direction": "backward",
        }
    )
    url = f"{LOKI_URL}/loki/api/v1/query_range?{params}"
    try:
        with urllib.request.urlopen(url, timeout=15) as resp:
            data = json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as exc:
        detail = exc.read().decode("utf-8", errors="replace").strip()
        log.warning("Loki query failed (%s): %s %s", expr, exc, detail)
        return f"(failed to query Loki: {exc}{f' — {detail}' if detail else ''})"
    except (urllib.error.URLError, TimeoutError, json.JSONDecodeError) as exc:
        log.warning("Loki query failed (%s): %s", expr, exc)
        return f"(failed to query Loki: {exc})"

    entries: list[tuple[int, str]] = []
    for stream in data.get("data", {}).get("result", []):
        labels = stream.get("stream", {})
        level = labels.get("level", "")
        for ts_str, line in stream.get("values", []):
            ts = int(ts_str)
            dt = datetime.datetime.fromtimestamp(ts / 1e9, tz=datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S")
            prefix = f"[{dt}Z{f' {level}' if level else ''}] "
            entries.append((ts, prefix + line))

    entries.sort(key=lambda item: item[0])
    return "\n".join(line for _, line in entries)


def _query_with_fallback(expr: str, start_ns: int, end_ns: int, limit: int) -> str:
    logs = query_loki(expr, start_ns, end_ns, limit=limit)
    if logs:
        return logs
    # A failed unit often stays in state="failed" longer than the dashboard window;
    # fall back to 7 days so we still capture the logs that caused the failure.
    week_ago_ns = end_ns - 7 * 24 * 3600 * 1_000_000_000
    if week_ago_ns < start_ns:
        return query_loki(expr, week_ago_ns, end_ns, limit=limit)
    return ""


def fetch_unit_logs(host: str, unit: str, start_ns: int, end_ns: int, source: str = "systemd") -> tuple[str, str]:
    if not SAFE_LABEL.fullmatch(host):
        return "", ""
    if source == "esphome":
        err_expr = f'{{cluster="esphome", host="{host}", level=~"emerg|emergency|alert|crit|critical|err|error|warning"}}'
        if unit and unit != "esphome" and SAFE_LABEL.fullmatch(unit):
            all_expr = f'{{cluster="esphome", host="{host}", application="{unit}"}}'
        else:
            all_expr = f'{{cluster="esphome", host="{host}"}}'
        return (
            _query_with_fallback(err_expr, start_ns, end_ns, limit=60),
            _query_with_fallback(all_expr, start_ns, end_ns, limit=120),
        )
    if not unit or unit == "host-errors" or not SAFE_LABEL.fullmatch(unit):
        err_expr = f'{{job="systemd-journal", host="{host}", level=~"emerg|alert|crit|err"}}'
        return _query_with_fallback(err_expr, start_ns, end_ns, limit=100), ""
    unit_lit = _escape_logql_string(unit)
    systemd_expr = f'{{job="systemd-journal", host="{host}", syslog_identifier="systemd"}} |= "{unit_lit}"'
    unit_expr = f'{{job="systemd-journal", host="{host}", systemd_unit="{unit}"}}'
    return (
        _query_with_fallback(systemd_expr, start_ns, end_ns, limit=60),
        _query_with_fallback(unit_expr, start_ns, end_ns, limit=120),
    )


PAGE_STYLE = """
body { font-family: system-ui, -apple-system, sans-serif; background: #111217; color: #d8d9da; margin: 0; padding: 24px; }
.card { max-width: 960px; margin: 0 auto; background: #181b1f; border: 1px solid #2c3235; border-radius: 8px; padding: 24px; }
h1 { margin: 0 0 8px; font-size: 20px; color: #fff; }
p.sub { margin: 0 0 20px; color: #9fa7b3; font-size: 14px; }
label { display: block; font-size: 13px; font-weight: 600; margin: 14px 0 6px; color: #c7d0d9; }
input[type=text], textarea { width: 100%; box-sizing: border-box; background: #111217; color: #e6edf3; border: 1px solid #30363d; border-radius: 6px; padding: 8px 10px; font-family: ui-monospace, monospace; font-size: 13px; }
textarea { min-height: 150px; resize: vertical; }
.row { display: grid; grid-template-columns: 1fr 1fr; gap: 14px; }
.targets { display: flex; gap: 12px; margin-top: 6px; }
.target-opt { flex: 1; display: flex; align-items: center; gap: 8px; background: #111217; border: 1px solid #30363d; border-radius: 6px; padding: 10px 12px; cursor: pointer; font-weight: 500; }
.actions { display: flex; gap: 12px; align-items: center; margin-top: 20px; }
button { background: #3274d9; color: #fff; border: none; border-radius: 6px; padding: 10px 18px; font-size: 14px; font-weight: 600; cursor: pointer; }
button:hover { background: #3b82f6; }
a { color: #6e9fff; text-decoration: none; font-size: 14px; }
a:hover { text-decoration: underline; }
.ok { background: #143622; border: 1px solid #2ea043; border-radius: 6px; padding: 14px; margin-bottom: 16px; }
.warn { background: #332701; border: 1px solid #d29922; border-radius: 6px; padding: 14px; margin-bottom: 16px; font-size: 13px; }
.err { background: #3c1618; border: 1px solid #f85149; border-radius: 6px; padding: 14px; margin-bottom: 16px; }
"""


def render_form(
    host: str,
    unit: str,
    target: str,
    systemd_logs: str,
    unit_logs: str,
    grafana_url: str,
    error: str = "",
    notice: str = "",
) -> str:
    err_html = f'<div class="err">{html.escape(error)}</div>' if error else ""
    notice_html = f'<div class="warn">{html.escape(notice)}</div>' if notice else ""
    remote_checked = "checked" if target != "local" else ""
    local_checked = "checked" if target == "local" else ""
    back_href = html.escape(grafana_url or "/d/failed-units")
    return f"""<!doctype html>
<html><head><meta charset="utf-8"><title>Send Failure to Oracle</title><style>{PAGE_STYLE}</style></head>
<body><div class="card">
  <h1>Send Failed Unit to Oracle</h1>
  <p class="sub">Fetches journal logs from Loki and opens a new Matrix room in Oracle's Space for diagnosis.</p>
  {err_html}
  {notice_html}
  <form method="POST" action="/triage">
    <input type="hidden" name="grafana_url" value="{html.escape(grafana_url)}">
    <div class="row">
      <div>
        <label for="host">Host</label>
        <input id="host" name="host" type="text" value="{html.escape(host)}" required>
      </div>
      <div>
        <label for="unit">Systemd Unit</label>
        <input id="unit" name="unit" type="text" value="{html.escape(unit)}" required>
      </div>
    </div>
    <label>Oracle Target</label>
    <div class="targets">
      <label class="target-opt"><input type="radio" name="target" value="remote" {remote_checked}> Remote Copilot (oracle-remote-chat, has /repos/kero0--NixOS)</label>
      <label class="target-opt"><input type="radio" name="target" value="local" {local_checked}> Local Oracle (qwen3.6-35b)</label>
    </div>
    <label for="note">Extra Note / Question (optional)</label>
    <input id="note" name="note" type="text" placeholder="e.g. Check if this started after the last nixos rebuild">
    <label for="systemd_logs">Systemd Lifecycle / Failure Logs</label>
    <textarea id="systemd_logs" name="systemd_logs">{html.escape(systemd_logs)}</textarea>
    <label for="unit_logs">Unit Journal Logs</label>
    <textarea id="unit_logs" name="unit_logs">{html.escape(unit_logs)}</textarea>
    <div class="actions">
      <button type="submit">Send to Oracle</button>
      <a href="{back_href}">Back to Grafana</a>
    </div>
  </form>
</div></body></html>"""


def render_result(host: str, unit: str, target: str, job_id: str, grafana_url: str) -> str:
    label = "Remote Copilot (oracle-remote-chat)" if target == "remote" else "Local Oracle (qwen3.6-35b)"
    back_href = html.escape(grafana_url or "/d/failed-units")
    return f"""<!doctype html>
<html><head><meta charset="utf-8"><title>Sent to Oracle</title><style>{PAGE_STYLE}</style></head>
<body><div class="card">
  <h1>Queued for {html.escape(label)}</h1>
  <div class="ok">
    Sent <strong>{html.escape(host)} / {html.escape(unit)}</strong> (job <code>{html.escape(job_id)}</code>).<br>
    Open <a href="{html.escape(ELEMENT_URL)}">Element</a> and check your Oracle Space for the new room: <code>Failed unit: {html.escape(host)} / {html.escape(unit)}</code>.
  </div>
  <a href="{back_href}">Back to Grafana</a>
</div></body></html>"""


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt: str, *args) -> None:
        log.info("%s - " + fmt, self.address_string(), *args)

    def _html(self, code: int, body: str) -> None:
        data = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _redirect(self, location: str) -> None:
        body = f'<!doctype html><meta http-equiv="refresh" content="0;url={html.escape(location)}"><a href="{html.escape(location)}">Open in Element</a>'.encode("utf-8")
        self.send_response(303)
        self.send_header("Location", location)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self) -> None:
        parsed = urllib.parse.urlsplit(self.path)
        if parsed.path not in ("/triage", "/triage/"):
            self._html(404, "<h1>Not Found</h1>")
            return
        qs = urllib.parse.parse_qs(parsed.query)
        host = (qs.get("host", [""])[0] or "").strip()
        unit = (qs.get("unit", [""])[0] or "").strip()
        source = (qs.get("source", ["systemd"])[0] or "systemd").strip()
        if source not in ("systemd", "esphome"):
            source = "systemd"
        target = (qs.get("target", ["remote"])[0] or "remote").strip()
        if target not in ("remote", "local"):
            target = "remote"

        # If Grafana expanded multi-value All (e.g. "{a,b}" or "$__all"), clear so user can type exact value
        if not SAFE_LABEL.fullmatch(host):
            host = ""
        if not SAFE_LABEL.fullmatch(unit):
            unit = ""

        now_ns = time.time_ns()
        end_ns = _parse_time_ns(qs.get("to", [None])[0], now_ns)
        start_ns = _parse_time_ns(qs.get("from", [None])[0], end_ns - 6 * 3600 * 1_000_000_000)

        systemd_logs, unit_logs = fetch_unit_logs(host, unit, start_ns, end_ns, source=source)
        if host and not unit:
            unit = "esphome" if source == "esphome" else "host-errors"

        notice = ""
        if host and not systemd_logs and not unit_logs:
            notice = (
                f"No matching logs found in Loki for {host} / {unit} in the selected window or past 7 days "
                "(the unit may have failed before Alloy started shipping logs). You can still paste logs below or send as-is."
            )

        if source == "esphome":
            grafana_url = f"{GRAFANA_URL}/d/esphome-logs"
            if host:
                grafana_url = f"{grafana_url}?{urllib.parse.urlencode({'var-device': host})}"
        else:
            grafana_url = f"{GRAFANA_URL}/d/failed-units"
            if host or unit:
                params = urllib.parse.urlencode(
                    {k: v for k, v in (("var-host", host), ("var-unit", unit)) if v}
                )
                grafana_url = f"{grafana_url}?{params}"
        self._html(200, render_form(host, unit, target, systemd_logs, unit_logs, grafana_url, notice=notice))

    def do_POST(self) -> None:
        parsed = urllib.parse.urlsplit(self.path)
        if parsed.path not in ("/triage", "/triage/"):
            self._html(404, "<h1>Not Found</h1>")
            return
        length = int(self.headers.get("Content-Length", "0") or "0")
        raw = self.rfile.read(min(length, 256 * 1024)).decode("utf-8", errors="replace")
        form = urllib.parse.parse_qs(raw, keep_blank_values=True)

        host = (form.get("host", [""])[0] or "").strip()
        unit = (form.get("unit", [""])[0] or "").strip()
        target = (form.get("target", ["remote"])[0] or "remote").strip()
        note = form.get("note", [""])[0]
        systemd_logs = form.get("systemd_logs", [""])[0]
        unit_logs = form.get("unit_logs", [""])[0]
        grafana_url = form.get("grafana_url", [""])[0]

        payload = json.dumps(
            {
                "host": host,
                "unit": unit,
                "target": target,
                "note": note,
                "systemd_logs": systemd_logs,
                "unit_logs": unit_logs,
                "grafana_url": grafana_url,
            }
        ).encode("utf-8")

        req = urllib.request.Request(
            f"{ORACLE_URL}/triage",
            data=payload,
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=20) as resp:
                result = json.loads(resp.read().decode("utf-8"))
        except urllib.error.HTTPError as exc:
            detail = exc.read().decode("utf-8", errors="replace")
            self._html(
                exc.code,
                render_form(host, unit, target, systemd_logs, unit_logs, grafana_url, error=f"Oracle rejected request ({exc.code}): {detail}"),
            )
            return
        except (urllib.error.URLError, TimeoutError, json.JSONDecodeError) as exc:
            self._html(
                502,
                render_form(host, unit, target, systemd_logs, unit_logs, grafana_url, error=f"Could not reach Oracle at {ORACLE_URL}: {exc}"),
            )
            return

        room_id = str(result.get("room_id") or "").strip()
        if room_id:
            element_room_url = f"{ELEMENT_URL}/#/room/{urllib.parse.quote(room_id, safe='!:')}"
            self._redirect(element_room_url)
            return

        self._html(200, render_result(host, unit, target, str(result.get("id", "")), grafana_url))


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(name)s: %(message)s")
    server = ThreadingHTTPServer((BIND, PORT), Handler)
    log.info("Listening on %s:%d (loki=%s, oracle=%s)", BIND, PORT, LOKI_URL, ORACLE_URL)
    server.serve_forever()


if __name__ == "__main__":
    main()
