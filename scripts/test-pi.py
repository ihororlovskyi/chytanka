"""Run Pi against a loopback-only fake model and a private fake Chytanka socket."""
import base64
import hashlib
import http.server
import json
import os
from pathlib import Path
import pty
import select
import shutil
import socket
import subprocess
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parents[1]
LABEL = "♆"


class Model(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        request = self.rfile.read(int(self.headers["Content-Length"]))
        self.server.prompts.append(LABEL in json.dumps(json.loads(request), ensure_ascii=False))
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        for delta, reason in [({"role": "assistant", "content": self.server.reply}, None), ({}, "stop")]:
            event = {"id": "local", "object": "chat.completion.chunk", "model": "test", "created": 1,
                     "choices": [{"index": 0, "delta": delta, "finish_reason": reason}]}
            self.wfile.write(("data: " + json.dumps(event) + "\n\n").encode())
        self.wfile.write(b"data: [DONE]\n\n")


def in_terminal(command, home, env, answered):
    """Runs the command in a terminal of its own and closes it a moment after the model has answered."""
    master, terminal = pty.openpty()
    process = subprocess.Popen(command, cwd=home, env=dict(env, TERM="xterm"), stdin=terminal, stdout=terminal,
                               stderr=terminal, start_new_session=True)
    os.close(terminal)
    try:
        deadline = time.monotonic() + 25
        settled = None
        while settled is None or time.monotonic() < settled:
            assert time.monotonic() < deadline, "Pi did not ask the model"
            # A full terminal would stop Pi.
            if select.select([master], [], [], 0.1)[0]:
                os.read(master, 65536)
            if answered() and settled is None:
                settled = time.monotonic() + 3
    finally:
        process.kill()
        process.wait()
        os.close(master)


def smoke(home, server, listener):
    agent = home / ".pi/agent"
    extensions = agent / "extensions"
    extensions.mkdir(parents=True)
    source = (ROOT / "Resources/chytanka-pi.ts").read_text()
    adapter = ROOT / "Resources/agent-stop.py"
    body = source.replace('"__CHYTANKA_ADAPTER__"', json.dumps(str(adapter), ensure_ascii=False))
    digest = base64.b64encode(hashlib.sha256(body.encode()).digest()).decode()
    (extensions / "chytanka.ts").write_text(f"// Chytanka Pi v1 sha256:{digest}\n" + body)
    (agent / "models.json").write_text(json.dumps({"providers": {"localtest": {
        "api": "openai-completions", "baseUrl": f"http://127.0.0.1:{server.server_port}/v1",
        "apiKey": "fake", "models": [{"id": "test"}]}}}))
    env = {"PATH": os.environ["PATH"], "HOME": str(home), "PI_CODING_AGENT_DIR": str(agent),
           "PI_SKIP_VERSION_CHECK": "1", "NO_PROXY": "127.0.0.1", "TERM": "dumb"}
    (home / ".chytanka").mkdir(mode=0o700)
    listener.bind(str(home / ".chytanka/agent.sock"))
    listener.settimeout(0.1)
    server.prompts = []
    # Only the session in a terminal is the user's own. A program runs "pi -p".
    for printed, enabled, reply, expected in [
        (False, True, "Answer.\n\n" + LABEL + " Тест.", ["Тест."]),
        (False, True, "Unmarked answer.", []),
        (False, False, LABEL + " Вимкнено.", []),
        (True, True, LABEL + " Рецензент.", []),
    ]:
        server.reply = reply
        messages = []
        done = threading.Event()

        def receive():
            while not done.is_set():
                try:
                    data, peer = listener.recvfrom(2048)
                except socket.timeout:
                    continue
                if data == b"\x03":
                    listener.sendto(bytes([enabled]), peer)
                elif len(data) == 9:
                    pass  # The end of the session.
                elif data[0] == 0x83:
                    # The session for the reading log: the key of the summary, the id and the folder.
                    assert Path(data[33:].split(b"\0")[1].decode()).samefile(home), data
                else:
                    messages.append((data[0], data[33:].decode()))

        thread = threading.Thread(target=receive)
        thread.start()
        try:
            command = [shutil.which("pi"), "--no-session", "--no-tools", "--no-skills",
                       "--no-context-files", "--model", "localtest/test"]
            if printed:
                subprocess.run([*command, "-p", "Synthetic test."], cwd=home, env=env, timeout=25, check=True,
                               stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
            else:
                in_terminal([*command, "Synthetic test."], home, env, lambda: server.prompts)
        finally:
            done.set()
            thread.join()
        assert server.prompts.pop() == (enabled and not printed)
        assert messages == [(3, text) for text in expected], messages
        print("Pi enabled:", enabled, "print mode:", printed, "summaries:", len(messages))


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="/tmp") as temp, \
            http.server.HTTPServer(("127.0.0.1", 0), Model) as server, \
            socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as listener:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        smoke(Path(temp), server, listener)
