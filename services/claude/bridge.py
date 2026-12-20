"""Matrix <-> Claude Code bridge.

Long-polls /sync as the bot account (access token, no login). Every
m.room.message from an allowed user is handed to `claude -p`. Each room is
its own Claude session, resumed on every message. The result goes back as
Markdown rendered to HTML. Invites from allowed users are accepted and all
others rejected. Messages in one room are handled one after another, and
different rooms run in parallel.

The bot cannot read end-to-end encrypted rooms (no olm/megolm here). In such
a room it says so once.

Chat commands (`!`, because Element swallows unknown `/commands`):
  !new    forget the session, the next message starts a fresh one
  !stop   kill the running Claude call (and drop queued messages)
  !help   this list

Configuration comes from the environment (see ./default.nix).
"""

import itertools
import json
import os
import queue
import re
import signal
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import markdown

HS = os.environ["MATRIX_HOMESERVER"].rstrip("/")
TOKEN = os.environ["MATRIX_TOKEN"].strip()
ALLOWED = {s.strip() for s in os.environ["MATRIX_ALLOWED"].split(",") if s.strip()}
CLAUDE = os.environ["CLAUDE_BIN"]
WORKDIR = os.environ["CLAUDE_WORKDIR"]
STATE_DIR = os.environ["BRIDGE_STATE"]
HEALTH_PORT = int(os.environ["HEALTH_PORT"])
TIMEOUT = int(os.environ.get("CLAUDE_TIMEOUT", "1800"))
APPEND_PROMPT = os.environ.get("CLAUDE_APPEND_PROMPT", "")
MCP_CONFIG = os.environ.get("CLAUDE_MCP_CONFIG", "")
CHUNK = 20000  # events are capped at 64 KiB

HELP = (
    "!new – start a fresh conversation in this room\n"
    "!stop – abort the running request\n"
    "!help – this message"
)
ENCRYPTED_NOTE = (
    "This room is end-to-end encrypted, I can't read it. "
    "Start a chat with encryption turned off."
)


def log(*args):
    print(*args, file=sys.stderr, flush=True)


# ── Matrix client-server API ──────────────────────────────────────────────


class Matrix:
    def __init__(self):
        self.txn = itertools.count()
        self.user_id = self.api("GET", "/_matrix/client/v3/account/whoami")["user_id"]

    def api(self, method, path, body=None, timeout=60, raw=False):
        data = json.dumps(body).encode() if body is not None else None
        req = urllib.request.Request(HS + path, data=data, method=method)
        req.add_header("Authorization", "Bearer " + TOKEN)
        if data is not None:
            req.add_header("Content-Type", "application/json")
        with urllib.request.urlopen(req, timeout=timeout) as r:
            out = r.read()
        return out if raw else json.loads(out or b"{}")

    def room(self, room_id, rest):
        return f"/_matrix/client/v3/rooms/{q(room_id)}/{rest}"

    def send(self, room_id, text):
        text = text.strip() or "(empty reply)"
        for part in chunks(text):
            html = markdown.markdown(part, extensions=["fenced_code", "tables", "sane_lists"])
            txn = f"{int(time.time() * 1000)}-{next(self.txn)}"
            self.api(
                "PUT",
                self.room(room_id, f"send/m.room.message/{txn}"),
                {
                    "msgtype": "m.text",
                    "body": part,
                    "format": "org.matrix.custom.html",
                    "formatted_body": html,
                },
            )

    def typing(self, room_id, on):
        try:
            self.api(
                "PUT",
                self.room(room_id, f"typing/{q(self.user_id)}"),
                {"typing": on, "timeout": 30000} if on else {"typing": False},
            )
        except Exception as e:
            log("typing failed:", repr(e))

    def read(self, room_id, event_id):
        try:
            self.api("POST", self.room(room_id, f"receipt/m.read/{q(event_id)}"), {})
        except Exception as e:
            log("receipt failed:", repr(e))

    def join(self, room_id):
        self.api("POST", f"/_matrix/client/v3/join/{q(room_id)}", {})

    def leave(self, room_id):
        self.api("POST", self.room(room_id, "leave"), {})

    def download(self, mxc):
        server, media = mxc.removeprefix("mxc://").split("/", 1)
        return self.api(
            "GET",
            f"/_matrix/client/v1/media/download/{q(server)}/{q(media)}",
            timeout=300,
            raw=True,
        )


def q(s):
    return urllib.parse.quote(s, safe="")


def chunks(text):
    while len(text) > CHUNK:
        cut = text.rfind("\n\n", 0, CHUNK)
        if cut < CHUNK // 2:
            cut = text.rfind("\n", 0, CHUNK)
        if cut < CHUNK // 2:
            cut = CHUNK
        yield text[:cut].rstrip()
        text = text[cut:].lstrip("\n")
    if text:
        yield text


# ── small JSON state files ────────────────────────────────────────────────


class Store:
    def __init__(self, name):
        self.path = os.path.join(STATE_DIR, name)
        self.lock = threading.Lock()
        try:
            with open(self.path) as fh:
                self.data = json.load(fh)
        except (OSError, ValueError):
            self.data = {}

    def get(self, key):
        with self.lock:
            return self.data.get(key)

    def set(self, key, value):
        with self.lock:
            if value is None:
                self.data.pop(key, None)
            else:
                self.data[key] = value
            tmp = self.path + ".tmp"
            with open(tmp, "w") as fh:
                json.dump(self.data, fh)
            os.replace(tmp, self.path)


# ── one conversation per room ─────────────────────────────────────────────


class Chat:
    def __init__(self, room_id, mx, sessions):
        self.room_id = room_id
        self.mx = mx
        self.sessions = sessions
        self.q = queue.Queue()
        self.proc = None
        self.stopped = False
        threading.Thread(target=self.worker, daemon=True).start()

    def stop(self):
        while not self.q.empty():
            try:
                self.q.get_nowait()
            except queue.Empty:
                break
        proc = self.proc
        if proc and proc.poll() is None:
            self.stopped = True
            os.killpg(proc.pid, signal.SIGTERM)
            return True
        return False

    def worker(self):
        while True:
            item = self.q.get()
            try:
                if item is None:  # !new
                    self.sessions.set(self.room_id, None)
                    self.mx.send(self.room_id, "New conversation.")
                else:
                    self.handle(item)
            except Exception as e:  # keep the worker alive
                log("room", self.room_id, "failed:", repr(e))
                try:
                    self.mx.send(self.room_id, f"Bridge error: {e}")
                except Exception:
                    pass

    def handle(self, prompt):
        done = threading.Event()

        def keep_typing():
            while not done.wait(20):
                self.mx.typing(self.room_id, True)

        self.mx.typing(self.room_id, True)
        threading.Thread(target=keep_typing, daemon=True).start()
        try:
            reply = self.ask(prompt, self.sessions.get(self.room_id))
        finally:
            done.set()
            self.mx.typing(self.room_id, False)
        self.mx.send(self.room_id, reply)

    def ask(self, prompt, session, retry=True):
        cmd = [CLAUDE, "-p", "--output-format", "json", "--dangerously-skip-permissions"]
        if APPEND_PROMPT:
            cmd += ["--append-system-prompt", APPEND_PROMPT]
        if MCP_CONFIG:
            cmd += ["--mcp-config", MCP_CONFIG]
        if session:
            cmd += ["--resume", session]

        self.stopped = False
        self.proc = subprocess.Popen(
            cmd,
            cwd=WORKDIR,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            start_new_session=True,  # !stop kills the whole tree
            # the bot's Matrix token stays out of Claude's environment
            env={k: v for k, v in os.environ.items() if not k.startswith("MATRIX_")},
        )
        try:
            out, err = self.proc.communicate(prompt, timeout=TIMEOUT)
        except subprocess.TimeoutExpired:
            os.killpg(self.proc.pid, signal.SIGKILL)
            self.proc.communicate()
            return f"Timed out after {TIMEOUT // 60} min."
        code = self.proc.returncode

        if self.stopped:
            return "Stopped."

        try:
            res = json.loads(out)
        except ValueError:
            res = None

        if isinstance(res, dict) and res.get("session_id"):
            self.sessions.set(self.room_id, res["session_id"])
            text = res.get("result") or ""
            if res.get("is_error"):
                sub = res.get("subtype")
                label = f"Error ({sub})" if sub and sub != "success" else "Error"
                return f"{label}: {text}".strip()
            return text

        log("claude exited", code, "stderr:", err.strip()[-2000:])
        if session and retry:
            # most likely the session is gone (e.g. ~/.claude wiped)
            self.sessions.set(self.room_id, None)
            return "(previous session could not be resumed, started a new one)\n\n" + self.ask(
                prompt, None, retry=False
            )
        tail = (err or out or "").strip()[-500:]
        return f"Claude failed (exit {code}).\n```\n{tail}\n```"


# ── event handling ────────────────────────────────────────────────────────


class Bot:
    def __init__(self, mx):
        self.mx = mx
        self.sessions = Store("sessions.json")
        self.sync_state = Store("sync.json")
        self.chats = {}
        self.encrypted = set()
        self.warned = set()
        self.last_sync = 0.0

    def chat(self, room_id):
        if room_id not in self.chats:
            self.chats[room_id] = Chat(room_id, self.mx, self.sessions)
        return self.chats[room_id]

    def on_invite(self, room_id, invite):
        inviter = None
        for ev in invite.get("invite_state", {}).get("events", []):
            if ev.get("type") == "m.room.member" and ev.get("state_key") == self.mx.user_id:
                inviter = ev.get("sender")
        if inviter in ALLOWED:
            log("joining", room_id, "invited by", inviter)
            self.mx.join(room_id)
        else:
            log("rejecting invite to", room_id, "from", inviter)
            self.mx.leave(room_id)

    def on_room(self, room_id, room, replay):
        events = room.get("state", {}).get("events", []) + room.get("timeline", {}).get("events", [])
        for ev in events:
            if ev.get("type") == "m.room.encryption":
                self.encrypted.add(room_id)
        if not replay:
            return
        for ev in room.get("timeline", {}).get("events", []):
            sender = ev.get("sender")
            if sender == self.mx.user_id or sender not in ALLOWED:
                continue
            if ev.get("type") == "m.room.encrypted":
                if room_id not in self.warned:
                    self.warned.add(room_id)
                    self.mx.send(room_id, ENCRYPTED_NOTE)
                continue
            if ev.get("type") == "m.room.message":
                self.on_message(room_id, ev)

    def on_message(self, room_id, ev):
        content = ev.get("content") or {}
        rel = content.get("m.relates_to") or {}
        if rel.get("rel_type") == "m.replace":
            return  # edits
        self.mx.read(room_id, ev["event_id"])
        chat = self.chat(room_id)
        msgtype = content.get("msgtype")

        if msgtype == "m.text":
            text = content.get("body", "")
            if rel.get("m.in_reply_to"):
                # drop the "> <@user> quoted" fallback of replies
                lines = text.split("\n")
                while lines and lines[0].startswith(">"):
                    lines.pop(0)
                text = "\n".join(lines)
            text = text.strip()
            cmd = text.lower()
            if cmd == "!stop":
                self.mx.send(room_id, "Stopping." if chat.stop() else "Nothing is running.")
            elif cmd == "!new":
                chat.q.put(None)
            elif cmd == "!help":
                self.mx.send(room_id, HELP)
            elif text:
                chat.q.put(text)

        elif msgtype in ("m.image", "m.file", "m.audio", "m.video") and content.get("url"):
            name = content.get("filename") or content.get("body") or "file"
            name = re.sub(r"[^A-Za-z0-9._-]", "_", os.path.basename(name))[:100] or "file"
            inbox = os.path.join(WORKDIR, "inbox")
            os.makedirs(inbox, exist_ok=True)
            path = os.path.join(inbox, f"{int(time.time())}-{name}")
            with open(path, "wb") as fh:
                fh.write(self.mx.download(content["url"]))
            mime = (content.get("info") or {}).get("mimetype", "?")
            caption = content.get("body") if content.get("filename") else ""
            text = f"Attached file ({mime}): {path}"
            if caption and caption != name:
                text = caption + "\n\n" + text
            chat.q.put(text)

    def run(self):
        flt = json.dumps(
            {
                "presence": {"not_types": ["*"]},
                "account_data": {"not_types": ["*"]},
                "room": {
                    "timeline": {"limit": 50},
                    "state": {"lazy_load_members": True},
                    "ephemeral": {"not_types": ["*"]},
                    "account_data": {"not_types": ["*"]},
                },
            }
        )
        since = self.sync_state.get("since")
        # first ever run: don't answer the history, only take the position
        replay = since is not None
        backoff = 5
        while True:
            params = {"filter": flt, "timeout": "30000" if replay else "0"}
            if since:
                params["since"] = since
            try:
                res = self.mx.api(
                    "GET", "/_matrix/client/v3/sync?" + urllib.parse.urlencode(params), timeout=90
                )
            except urllib.error.HTTPError as e:
                if e.code in (401, 403):
                    sys.exit(f"sync refused ({e.code}): bad MATRIX_TOKEN?")
                log("sync failed:", repr(e))
                time.sleep(backoff)
                backoff = min(backoff * 2, 300)
                continue
            except Exception as e:
                log("sync failed:", repr(e))
                time.sleep(backoff)
                backoff = min(backoff * 2, 300)
                continue
            backoff = 5
            self.last_sync = time.time()

            rooms = res.get("rooms", {})
            for room_id, inv in rooms.get("invite", {}).items():
                try:
                    self.on_invite(room_id, inv)
                except Exception as e:
                    log("invite", room_id, "failed:", repr(e))
            for room_id, room in rooms.get("join", {}).items():
                try:
                    self.on_room(room_id, room, replay)
                except Exception as e:
                    log("room", room_id, "failed:", repr(e))

            since = res["next_batch"]
            self.sync_state.set("since", since)
            replay = True


# ── health endpoint for the monitoring probe ──────────────────────────────


def serve_health(bot):
    class Health(BaseHTTPRequestHandler):
        def do_GET(self):
            ok = time.time() - bot.last_sync < 300
            body = b"ok\n" if ok else b"no recent sync\n"
            self.send_response(200 if ok else 503)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *args):
            pass

    srv = ThreadingHTTPServer(("0.0.0.0", HEALTH_PORT), Health)
    threading.Thread(target=srv.serve_forever, daemon=True).start()


def main():
    if not ALLOWED:
        sys.exit("MATRIX_ALLOWED is empty, refusing to start")
    os.makedirs(WORKDIR, exist_ok=True)
    mx = Matrix()
    bot = Bot(mx)
    serve_health(bot)
    log(f"logged in as {mx.user_id}, {len(ALLOWED)} allowed user(s)")
    bot.run()


if __name__ == "__main__":
    main()
