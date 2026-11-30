"""Tests for agent_tools' mail tools against a real mu index, no network.

python3 -I test_agent_mail.py path/to/agent_tools.py path/to/mu
"""

import asyncio
import importlib.util
import os
import subprocess
import sys
import tempfile
import time
from email.utils import formatdate
from pathlib import Path

TOOLS, MU = Path(sys.argv[1]).resolve(), sys.argv[2]
sys.dont_write_bytecode = True
tmp = Path(tempfile.mkdtemp())
maildir, muhome = tmp / "maildir", tmp / "mu"
fails = 0


def check(name, ok, detail=""):
    global fails
    fails += not ok
    print(f"{'ok  ' if ok else 'FAIL'} {name}{'' if ok else ': ' + str(detail)}")


def put(folder: str, name: str, days_ago: float, headers: str, body: str) -> Path:
    d = maildir / folder
    for sub in ("cur", "new", "tmp"):
        (d / sub).mkdir(parents=True, exist_ok=True)
    f = d / "cur" / name
    f.write_text(f"{headers}\nDate: {formatdate(time.time() - days_ago * 86400, localtime=True)}\nMessage-ID: <{name.split(':')[0]}@example.com>\n\n{body}")
    return f


gmail = "kbakheat-gmail/[Gmail]/All Mail"
put(gmail, "1001.1,U=1:2,", 1, "From: Alice <alice@example.com>\nTo: kbakheat@gmail.com\nSubject: Dinner Friday", "Are we still on for Friday?")
put(gmail, "1002.2,U=2:2,S", 2, "From: bank@example.com\nTo: kbakheat@gmail.com\nSubject: Your statement\nContent-Type: text/html", "<p>Your <b>balance</b> is ready</p>")
put(gmail, "1003.3,U=3:2,S", 400, "From: Old Friend <old@example.com>\nTo: kbakheat@gmail.com\nSubject: Long ago", "from last year")
put(
    "kbakheat3-gatech/INBOX",
    "2001.4,U=1:2,",
    1,
    'From: prof@gatech.edu\nTo: kbakheat3@gatech.edu\nSubject: Grades\nMIME-Version: 1.0\nContent-Type: multipart/mixed; boundary="b"',
    '--b\nContent-Type: text/plain\n\nsee attached\n--b\nContent-Type: application/pdf\nContent-Disposition: attachment; filename="grades.pdf"\n\nJVBERi0=\n--b--\n',
)
# a message that's really a symlink out of the backup
(tmp / "secret").write_text("From: x\n\nnot mail")
(maildir / gmail / "cur" / "1004.5,U=4:2,S").symlink_to(tmp / "secret")

env = {**os.environ, "HOME": str(tmp)}
for args in (["init", f"--muhome={muhome}", f"--maildir={maildir}", "--my-address=kbakheat@gmail.com", "--quiet"], ["index", f"--muhome={muhome}", "--quiet"]):
    subprocess.run([MU, *args], check=True, env=env)

os.environ.update({"AGENT_TOOLS": "mail", "AGENT_STATE": str(tmp / "state"), "MAIL_DIR": str(maildir), "MU_HOME": str(muhome), "MU": MU})
spec = importlib.util.spec_from_file_location("agent_tools", TOOLS)
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
from mcp.server.mcpserver.exceptions import ToolError  # noqa: E402


def search(**kw):
    a = {"query": None, "sender": None, "subject": None, "account": None, "unread_only": False, "days": 7, "limit": 10} | kw
    return mod._search(a["query"], a["sender"], a["subject"], a["account"], a["unread_only"], a["days"], a["limit"])


def refused(fn, *args) -> bool:
    try:
        fn(*args)
    except ToolError:
        return True
    return False


tools = {t.name for t in asyncio.run(mod.mcp.list_tools())}
check("mail_search and mail_read are there, nothing sends", {"mail_search", "mail_read"} <= tools and "mail_send" not in tools, tools)

r = search(sender="alice")
check("by sender", [m["subject"] for m in r] == ["Dinner Friday"], r)
check("result has account, id and unread", r and r[0]["account"] == "kbakheat-gmail" and r[0]["id"] == f"{gmail}/1001.1,U=1" and r[0]["unread"] is True, r)
check("newest first across accounts", [m["subject"] for m in search()][:2] in (["Dinner Friday", "Grades"], ["Grades", "Dinner Friday"]) and search()[-1]["subject"] == "Your statement", search())
check("unread only", {m["subject"] for m in search(unread_only=True)} == {"Dinner Friday", "Grades"}, search(unread_only=True))
check("days limits it", "Long ago" not in {m["subject"] for m in search()})
check("and goes back years", "Long ago" in {m["subject"] for m in search(days=1000)})
check("by subject phrase", [m["subject"] for m in search(subject="your statement")] == ["Your statement"])
check("one account", [m["subject"] for m in search(account="kbakheat3-gatech")] == ["Grades"])
check("words in the body", [m["subject"] for m in search(query="balance")] == ["Your statement"], search(query="balance"))
check("the symlink isn't offered", all("1004" not in m["id"] for m in search(days=1000)))
check("a query that looks like an option is just words", search(query="--help") == [])
check("wildcards and quotes don't break out", isinstance(search(query='x" OR from:* ("'), list))
check("a bad account name is refused", refused(lambda: search(account="../x")))

m = mod._read(f"{gmail}/1002.2,U=2")
check("read: html comes back as text", "balance is ready" in m["body"] and "<b>" not in m["body"], m)
m = mod._read("kbakheat3-gatech/INBOX/2001.4,U=1")
check("read: attachments are named", m["attachments"] == ["grades.pdf"] and "see attached" in m["body"], m)
f = maildir / gmail / "cur" / "1001.1,U=1:2,"
f.rename(f.with_name("1001.1,U=1:2,RS"))
check("read: still found after its flags changed", "Friday" in mod._read(f"{gmail}/1001.1,U=1")["body"])
for bad in ("../../secret", "/etc/passwd", f"{gmail}/../../../../secret", f"{gmail}/1004.5,U=4", f"{gmail}/*", "1001.1,U=1", f"{gmail}/1001.1,U=1/../x", ""):
    check(f"read: refuses {bad!r}", refused(mod._read, bad))

mod.MU_HOME = str(tmp / "empty")
check("search before the first index says so", refused(search))

print(f"\n{fails} failed")
sys.exit(1 if fails else 0)
