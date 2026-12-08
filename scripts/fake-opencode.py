#!/usr/bin/env python3
"""Minimal fake of the OpenCode HTTP/SSE surface the panel uses.

Deterministic, no model calls, no cost. Prompt bodies are appended to
`--prompt-log` so tests can assert exactly which context layers were sent.

Modes are picked from the user text so the panel can be driven by typing:
  contains ERROR  -> execution.failed with a 429 provider error
  contains SLOW   -> 60 chunks at 200 ms (stop / streaming tests)
  contains CODE   -> fenced python block plus display math
  otherwise       -> short two-chunk answer

Usage: scripts/fake-opencode.py --port 50051 --prompt-log /tmp/prompts.jsonl
"""
import argparse
import base64
import os
import json
import re
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ARGS = None
LOCK = threading.Lock()
SUBSCRIBERS = []          # list of queue-like lists
SESSIONS = {}             # id -> {"cancelled": bool}
PROMPTS = []
COUNTER = [0]
FLAKY_SESSIONS = set()
MODELS = [
    ("opencode", "free-fast", "Free Fast"),
    ("opencode", "free-smart", "Free Smart"),
    ("deepseek", "deepseek-flash", "DeepSeek Flash"),
    ("google-billing", "gemini-3-flash", "Gemini 3 Flash"),
    ("openrouter", "qwen/qwen4-35b", "Qwen4 35B"),
]
PROVIDERS = [("opencode", "OpenCode API"), ("deepseek", "DeepSeek"),
             ("google-billing", "Google (Billing)"), ("openrouter", "OpenRouter")]


def next_id(prefix):
    COUNTER[0] += 1
    return f"{prefix}_{COUNTER[0]:06d}"


def emit(session_id, etype, payload=None):
    body = {"id": next_id("evt"), "created": int(time.time() * 1000),
            "type": etype, "data": dict(payload or {})}
    body["data"].setdefault("sessionID", session_id)
    frame = ("data: " + json.dumps(body, ensure_ascii=False) + "\n\n").encode()
    with LOCK:
        dead = []
        for queue in SUBSCRIBERS:
            try:
                queue.append(frame)
            except Exception:
                dead.append(queue)
        for queue in dead:
            SUBSCRIBERS.remove(queue)


def heartbeat():
    frame = b": heartbeat\n\n"
    with LOCK:
        for queue in SUBSCRIBERS:
            queue.append(frame)


def sleep_cancellable(session_id, seconds):
    end = time.time() + seconds
    while time.time() < end:
        if SESSIONS.get(session_id, {}).get("cancelled"):
            return False
        time.sleep(min(0.02, max(0, end - time.time())))
    return not SESSIONS.get(session_id, {}).get("cancelled")


def run_turn(session_id, text, mode):
    model = SESSIONS.get(session_id, {}).get("model") or {
        "id": "fake-model", "providerID": "fake", "variant": None}
    emit(session_id, "session.step.started", {"agent": "plan", "model": model})
    if not sleep_cancellable(session_id, 2.5 if mode == "wait" else 0.15):
        return
    if mode == "compact":
        emit(session_id, "session.compaction.ended")
        mode = "normal"
    emit(session_id, "session.step.first-token")
    emit(session_id, "session.text.started")
    if mode == "tool":
        emit(session_id, "session.tool.called", {
            "tool": {"name": "notion-fetch"}, "callID": "call_fake"})
        if not sleep_cancellable(session_id, 0.9):
            return
        emit(session_id, "session.tool.success", {
            "tool": {"name": "notion-fetch"}, "callID": "call_fake"})

    if mode == "multi":
        emit(session_id, "session.reasoning.started")
        emit(session_id, "session.reasoning.delta", {"delta": "First thought about the page."})
        emit(session_id, "session.reasoning.ended",
             {"text": "First thought about the page."})
        emit(session_id, "session.text.started")
        emit(session_id, "session.text.delta", {"delta": "Part one answer."})
        emit(session_id, "session.text.ended", {"text": "Part one answer."})
        emit(session_id, "session.tool.called", {
            "tool": {"name": "notion-fetch"}, "callID": "call_multi"})
        if not sleep_cancellable(session_id, 0.25):
            return
        emit(session_id, "session.tool.success", {
            "tool": {"name": "notion-fetch"}, "callID": "call_multi"})
        emit(session_id, "session.reasoning.started")
        emit(session_id, "session.reasoning.delta", {"delta": "Second thought after the tool."})
        emit(session_id, "session.reasoning.ended",
             {"text": "Second thought after the tool."})
        emit(session_id, "session.text.started")
        emit(session_id, "session.text.delta", {"delta": "Part two answer."})
        emit(session_id, "session.text.ended", {"text": "Part two answer."})
        emit(session_id, "session.usage.updated", {
            "cost": 0.0001,
            "tokens": {"input": 1, "output": 2, "reasoning": 0,
                       "cache": {"read": 0, "write": 0}}})
        emit(session_id, "session.execution.succeeded")
        return

    if mode == "flaky":
        if session_id not in FLAKY_SESSIONS:
            FLAKY_SESSIONS.add(session_id)
            emit(session_id, "session.execution.failed", {
                "error": {"type": "provider.overloaded",
                          "message": "Temporary overload (fake); retry to succeed.",
                          "status": 503}})
            return

    if mode in ("write", "shell"):
        rid = next_id("per")
        action = "bash" if mode == "shell" else "notion_notion-update-page"
        event = threading.Event()
        session = SESSIONS.setdefault(session_id, {})
        session["permission_event"] = event
        session["permission_reply"] = None
        emit(session_id, "permission.asked", {
            "id": rid, "action": action,
            "sessionID": session_id})
        print("permission asked", rid, flush=True)
        if not event.wait(timeout=25):
            emit(session_id, "session.execution.failed", {
                "error": {"type": "permission.timeout", "message": "permission timed out"}})
            return
        decision = session.get("permission_reply")
        print("permission reply", decision, flush=True)
        verb = "Shell" if mode == "shell" else "Write"
        reply = f"{verb} denied (fake)." if decision == "reject" else f"{verb} approved (fake)."
        emit(session_id, "session.text.started")
        emit(session_id, "session.text.delta", {"delta": reply, "assistantMessageID": "msg_fake"})
        emit(session_id, "session.text.ended", {"text": reply, "assistantMessageID": "msg_fake"})
        emit(session_id, "session.usage.updated", {
            "cost": 0.0001,
            "tokens": {"input": 1, "output": 1, "reasoning": 0,
                       "cache": {"read": 0, "write": 0}}})
        emit(session_id, "session.execution.succeeded")
        return

    if mode == "error":
        if not sleep_cancellable(session_id, 0.3):
            return
        emit(session_id, "session.execution.failed", {
            "error": {
                "type": "provider.free-limit",
                "message": "Free usage limit reached. Connect a provider or subscribe "
                           "to OpenCode Go to keep going, or switch models.",
                "status": 429,
                "retryAfterMs": 72390000,
            }
        })
        return

    if mode == "code":
        reply = ("Here is how it works:\n\n"
                 "```python\n"
                 "def integral(n=1000):\n"
                 "    return sum((i / n) ** 2 for i in range(n)) / n\n\n"
                 "print(integral())\n"
                 "```\n\n"
                 "And the closed form:\n\n"
                 "$$\\int_0^1 x^2\\,dx = \\frac{1}{3}$$\n")
        split = reply.index("```\n\n") + len("```\n\n")
        first, rest = reply[:split], reply[split:]
        chunks = [first[i:i + 9] for i in range(0, len(first), 9)]
    elif mode == "bold":
        reply = ("这是**加粗的中文文字**，紧接着是普通文字，对比应该明显。\n\n"
                 "This is **bold English text** next to regular text.\n\n"
                 "普通段落里的 `inline code` 和 **加粗的\"引号\"内容**。\n")
        chunks = [reply[i:i + 7] for i in range(0, len(reply), 7)]
    elif mode == "image":
        reply = ("Here is an image:\n\n"
                 "![test image](https://invalid.invalid/x.png)\n\n"
                 "(the URL is intentionally broken)\n")
        chunks = [reply[i:i + 9] for i in range(0, len(reply), 9)]
    elif mode == "slow":
        reply = "".join(f"line {i}\n" for i in range(1, 61))
        chunks = [reply[i:i + 24] for i in range(0, len(reply), 24)]
    else:
        reply = "ok. This is a deterministic reply from the fake server."
        chunks = [reply[:10], reply[10:]]

    for chunk in chunks:
        if not sleep_cancellable(session_id, 0.2 if mode == "slow" else 0.04):
            return
        emit(session_id, "session.text.delta", {"delta": chunk, "assistantMessageID": "msg_fake"})
    if mode == "code":
        # The fence is closed here: the panel's 300 ms idle render fires, then
        # `rest` arrives as a plain tail. Nothing already rendered changes.
        if not sleep_cancellable(session_id, 0.5):
            return
        for chunk in [rest[i:i + 9] for i in range(0, len(rest), 9)]:
            if not sleep_cancellable(session_id, 0.15):
                return
            emit(session_id, "session.text.delta", {"delta": chunk, "assistantMessageID": "msg_fake"})
    if not sleep_cancellable(session_id, 0.05):
        return
    SESSIONS.setdefault(session_id, {}).setdefault("messages", []).append({
        "id": next_id("msg"), "type": "assistant",
        "content": [
            {"type": "reasoning", "text": "The user asked a deterministic test prompt; "
                                          "answering from the canned response."},
            {"type": "text", "text": reply},
        ],
        "time": {"created": int(time.time() * 1000)}})
    emit(session_id, "session.text.ended", {"text": reply, "assistantMessageID": "msg_fake"})
    emit(session_id, "session.usage.updated", {
        "cost": 0.0001,
        "tokens": {"input": 10, "output": 20, "reasoning": 0,
                   "cache": {"read": 0, "write": 0}},
    })
    emit(session_id, "session.execution.succeeded")


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def _auth(self):
        header = self.headers.get("Authorization", "")
        if not header.startswith("Basic "):
            self._send(401, {"error": "unauthorized"})
            return False
        try:
            base64.b64decode(header[6:]).decode()
        except Exception:
            self._send(401, {"error": "unauthorized"})
            return False
        return True

    def _send(self, status, payload=None, raw=None):
        if raw is not None:
            body = raw
        elif payload is None:
            body = b""
        else:
            body = json.dumps(payload, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if body:
            self.wfile.write(body)

    def _body(self):
        length = int(self.headers.get("Content-Length") or 0)
        if not length:
            return {}
        try:
            return json.loads(self.rfile.read(length) or b"{}")
        except Exception:
            return {}

    def do_GET(self):
        if not self._auth():
            return
        if self.path == "/api/agent":
            self._send(200, {"data": [{"name": "plan"}, {"name": "build"}]})
        elif self.path.startswith("/api/model"):
            rows = [{"id": mid, "modelID": mid, "providerID": provider, "name": name,
                     "type": "chat"} for provider, mid, name in MODELS]
            self._send(200, {"data": rows})
        elif self.path.startswith("/api/mcp"):
            state = os.environ.get("FAKE_MCP", "connected")
            status = {"status": state}
            if state != "connected": status["error"] = "test mcp offline"
            self._send(200, {"data": [{"name": "notion", "status": status}]})
        elif self.path.startswith("/api/provider"):
            rows = [{"id": pid, "name": name} for pid, name in PROVIDERS]
            self._send(200, {"data": rows})
        elif self.path.split("?")[0] == "/api/session":
            rows = [{"id": sid, "title": "fake", "parentID": None,
                     "time": {"updated": int(time.time() * 1000)},
                     "location": {"directory": ARGS.workspace}}
                    for sid in SESSIONS]
            self._send(200, {"data": rows})
        elif self.path.startswith("/api/session/") and self.path.endswith("/message"):
            sid = self.path.split("/")[3]
            self._send(200, {"data": SESSIONS.get(sid, {}).get("messages", [])})
        elif self.path == "/api/event":
            self._stream()
        else:
            self._send(404, {"error": "not found"})

    def _stream(self):
        queue = []
        with LOCK:
            SUBSCRIBERS.append(queue)
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Connection", "keep-alive")
        self.end_headers()
        self.wfile.write(('data: {"type":"server.connected","data":{"stream":"fake"}}\n\n').encode())
        self.wfile.flush()
        last_beat = time.time()
        try:
            while True:
                if queue:
                    frame = queue.pop(0)
                    self.wfile.write(frame)
                    self.wfile.flush()
                    continue
                if time.time() - last_beat > 5:
                    self.wfile.write(b": heartbeat\n\n")
                    self.wfile.flush()
                    last_beat = time.time()
                time.sleep(0.01)
        except (BrokenPipeError, ConnectionResetError):
            pass
        finally:
            with LOCK:
                if queue in SUBSCRIBERS:
                    SUBSCRIBERS.remove(queue)

    def do_POST(self):
        if not self._auth():
            return
        if self.path == "/api/session":
            body = self._body()
            sid = next_id("ses_fake")
            SESSIONS[sid] = {"cancelled": False}
            self._send(200, {"data": {"id": sid, "title": body.get("title", "")}})
            return
        match = re.match(r"^/api/session/([^/]+)/permission/([^/]+)/reply$", self.path)
        if match:
            sid, rid = match.group(1), match.group(2)
            body = self._body()
            decision = body.get("decision", "reject")
            session = SESSIONS.setdefault(sid, {})
            session["permission_reply"] = decision
            SESSIONS.get(sid, {}).get("permission_event") and SESSIONS[sid]["permission_event"].set()
            emit(sid, "permission.replied", {"requestID": rid, "decision": decision})
            self._send(200, {"data": {"decision": decision}})
            return
        match = re.match(r"^/api/session/([^/]+)/(prompt|interrupt|agent|model)$", self.path)
        if match:
            sid, action = match.group(1), match.group(2)
            body = self._body()
            if action == "prompt":
                text = body.get("text", "")
                record = {"at": time.time(), "session": sid, "text": text}
                SESSIONS.setdefault(sid, {}).setdefault("messages", []).append({
                    "id": next_id("msg"), "type": "user",
                    "content": [{"type": "text", "text": text}],
                    "time": {"created": int(time.time() * 1000)}})
                with LOCK:
                    PROMPTS.append(record)
                with open(ARGS.prompt_log, "a", encoding="utf-8") as handle:
                    handle.write(json.dumps(record, ensure_ascii=False) + "\n")
                SESSIONS.setdefault(sid, {"cancelled": False})["cancelled"] = False
                mode = "normal"
                if "COMPACT" in text:
                    mode = "compact"
                elif "ERROR" in text:
                    mode = "error"
                elif "SLOW" in text:
                    mode = "slow"
                elif "CODE" in text:
                    mode = "code"
                elif "BOLD" in text:
                    mode = "bold"
                elif "WAIT" in text:
                    mode = "wait"
                elif "WRITE" in text:
                    mode = "write"
                elif "TOOL" in text:
                    mode = "tool"
                elif "FLAKY" in text:
                    mode = "flaky"
                elif "IMAGE" in text:
                    mode = "image"
                elif "MULTI" in text:
                    mode = "multi"
                elif "SHELL" in text:
                    mode = "shell"
                threading.Thread(target=run_turn, args=(sid, text, mode), daemon=True).start()
                self._send(200, {"data": {"queued": True}})
            elif action == "model":
                selected = body.get("model") or {}
                print("model set", sid, selected.get("providerID"), selected.get("id"), flush=True)
                SESSIONS.setdefault(sid, {})["model"] = {
                    "id": selected.get("id"), "providerID": selected.get("providerID"),
                    "variant": selected.get("variant")}
                self._send(200, {"data": selected})
            elif action == "interrupt":
                print("interrupt", sid, flush=True)
                SESSIONS.setdefault(sid, {})["cancelled"] = True
                emit(sid, "session.execution.interrupted")
                self._send(200, {"data": {"interrupted": True}})
            else:
                self._send(200, {"data": {}})
            return
        self._send(404, {"error": "not found"})

    def do_PATCH(self):
        if not self._auth():
            return
        match = re.match(r"^/api/session/([^/]+)$", self.path)
        if match:
            body = self._body()
            SESSIONS.setdefault(match.group(1), {})["permissions"] = body.get("permissions")
            self._send(204)
            return
        self._send(404, {"error": "not found"})

    def do_DELETE(self):
        if not self._auth():
            return
        match = re.match(r"^/api/session/([^/]+)$", self.path)
        if match:
            SESSIONS.pop(match.group(1), None)
            self._send(204)
            return
        self._send(404, {"error": "not found"})


def main():
    global ARGS
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=50051)
    parser.add_argument("--prompt-log", default="/tmp/fake-prompts.jsonl")
    parser.add_argument("--workspace", default="/tmp/notionalia-ws3")
    parser.add_argument("--heartbeat-only", action="store_true")
    ARGS = parser.parse_args()
    open(ARGS.prompt_log, "w").close()
    server = ThreadingHTTPServer(("127.0.0.1", ARGS.port), Handler)
    server.daemon_threads = True
    print(f"fake opencode on 127.0.0.1:{ARGS.port}, prompts -> {ARGS.prompt_log}", flush=True)
    threading.Thread(target=lambda: (time.sleep(3600), server.shutdown()), daemon=True).start()
    server.serve_forever()


if __name__ == "__main__":
    main()
