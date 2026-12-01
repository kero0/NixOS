"""Tests for agent_tools' mail tools against a real mu index, no network.

python3 -I test_agent_mail.py path/to/agent_tools.py path/to/mu path/to/oracle_mail.py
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

TOOLS, MU, ORACLE_MAIL = Path(sys.argv[1]).resolve(), sys.argv[2], Path(sys.argv[3]).resolve()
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
# mail-sync indexes right after mbsync renames things
subprocess.run([MU, "index", f"--muhome={muhome}", "--quiet"], check=True, env=env)
for bad in ("../../secret", "/etc/passwd", f"{gmail}/../../../../secret", f"{gmail}/1004.5,U=4", f"{gmail}/*", "1001.1,U=1", f"{gmail}/1001.1,U=1/../x", ""):
    check(f"read: refuses {bad!r}", refused(mod._read, bad))

# oracle-mail: forget takes a message out for good, and it stays out
forgotten = tmp / "forgotten"
mail_env = {**env, "MU": MU, "MU_HOME": str(muhome), "MAIL_DIR": str(maildir), "MAIL_FORGOTTEN": str(forgotten), "MAIL_LOCK": str(tmp / ".lock")}
mod.FORGOTTEN = forgotten


def oracle_mail(*args, stdin=""):
    return subprocess.run([sys.executable, "-I", str(ORACLE_MAIL), *args], env=mail_env, capture_output=True, text=True, input=stdin, check=False)


r = oracle_mail("find", "from:alice")
check("oracle-mail find lists it", r.returncode == 0 and "Dinner Friday" in r.stdout and "1 found" in r.stdout, r.stdout + r.stderr)
r = oracle_mail("forget", "from:alice", stdin="n\n")
check("forget asks, and no means nothing changes", r.returncode == 1 and not forgotten.exists() and search(sender="alice"), r.stdout + r.stderr)
check("forget with nothing matching says so", oracle_mail("forget", "--yes", "from:nobody").returncode == 1)
r = oracle_mail("forget", "--yes", "from:alice")
check("forget deletes it", r.returncode == 0 and not any((maildir / gmail / "cur").glob("1001.1,U=1*")), r.stdout + r.stderr)
check("and keeps its message id", forgotten.read_text() == "1001.1,U=1@example.com\n", forgotten.read_text())
check("and mu doesn't know it any more", subprocess.run([MU, "find", f"--muhome={muhome}", "--", "from:alice"], capture_output=True, env=env).returncode == 2)
check("the agent doesn't see it", search(sender="alice", days=1000) == [])
check("oracle-mail forgotten lists it", oracle_mail("forgotten").stdout.split() == ["1001.1,U=1@example.com"])
# a copy turns up again in another folder (moved on the server)
put("kbakheat3-gatech/Archive", "3001.9,U=9:2,S", 1, "From: Alice <alice@example.com>\nTo: kbakheat@gmail.com\nSubject: Dinner Friday", "Are we still on for Friday?")
again = maildir / "kbakheat3-gatech/Archive/cur/3001.9,U=9:2,S"
again.write_text(again.read_text().replace("Message-ID: <3001.9,U=9@example.com>", "Message-ID: <1001.1,U=1@example.com>"))
subprocess.run([MU, "index", f"--muhome={muhome}", "--quiet"], check=True, env=env)
check("a copy that comes back is hidden from the agent", search(sender="alice") == [])
check("and can't be read by id", refused(mod._read, "kbakheat3-gatech/Archive/3001.9,U=9"))
r = oracle_mail("purge")
check("purge deletes the copy", r.returncode == 0 and not again.exists() and "purged 1" in r.stdout, r.stdout + r.stderr)
check("the rest is untouched", {m["subject"] for m in search(days=1000)} == {"Your statement", "Grades", "Long ago"}, search(days=1000))

# mail_new: what the mail watcher sees
mod.ME = {"kbakheat@gmail.com"}
check("mail_new: the first look only learns what's there", mod._new("watch", 25) == [] and (tmp / "state" / "mail-seen-watch.json").exists())
put(gmail, "4001.10,U=10:2,", 0.01, "From: Carol <carol@example.com>\nTo: kbakheat@gmail.com\nSubject: Lease renewal", "Please sign the lease renewal by Friday or it lapses.")
put(gmail, "4002.11,U=11:2,", 0.01, "From: Kirols <kbakheat@gmail.com>\nTo: carol@example.com\nSubject: Re: Lease renewal", "will do")
put(gmail, "4003.12,U=12:2,S", 0.01, "From: Dan <dan@example.com>\nTo: kbakheat@gmail.com\nSubject: Already read", "seen on the phone")
put(gmail, "4004.13,U=13:2,", 10, "From: Erin <erin@example.com>\nTo: kbakheat@gmail.com\nSubject: Old backfill", "from last week")
put(gmail, "4005.14,U=14:2,", 0.01, "From: Fay <fay@example.com>\nTo: kbakheat@gmail.com\nSubject: Forget me", "secret")
with forgotten.open("a") as f:
    f.write("4005.14,U=14@example.com\n")
subprocess.run([MU, "index", f"--muhome={muhome}", "--quiet"], check=True, env=env)
r = mod._new("watch", 25)
check("mail_new: only new unread mail to him", [m["subject"] for m in r] == ["Lease renewal"], [m["subject"] for m in r])
check("mail_new: with the start of it", r and "sign the lease renewal by Friday" in r[0]["preview"], r)
check("mail_new: its id works with mail_read", r and "Friday" in mod._read(r[0]["id"])["body"])
check("mail_new: each message once", mod._new("watch", 25) == [])
check("mail_new: another cursor has its own state", mod._new("other", 25) == [])
check("mail_new: bad cursor names are refused", refused(mod._new, "../x", 25) and refused(mod._new, "", 25))

mod.MU_HOME = str(tmp / "empty")
check("search before the first index says so", refused(search))

print(f"\n{fails} failed")
sys.exit(1 if fails else 0)
