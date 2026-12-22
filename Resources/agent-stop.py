"""Claude Code, Codex CLI and Pi summary adapter. Never start an app, run a shell or open a transcript."""
import hashlib
import json
import os
from pathlib import Path
import re
import socket
import stat
import sys


LESYA = "Підсумок для Лесі:"
CHYTANKA = "Підсумок для Читанки:"


def endpoint():
  directory = Path.home() / ".chytanka"
  info = directory.lstat()
  if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
    raise PermissionError()
  name = "agent-dev.sock" if "Chytanka Dev.app" in Path(__file__).parts else "agent.sock"
  return directory / name


def source(mode):
  return {"codex": 2, "pi": 3}.get(mode, 1)


def enabled(mode):
  # Ask the running app. The prompt and reply never travel over this channel.
  try:
    server = endpoint()
    path = server.parent / ("q" + os.urandom(6).hex())
    with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as client:
      client.settimeout(0.3)
      client.bind(str(path))
      try:
        client.sendto(bytes([source(mode)]), str(server))
        return client.recv(1) == b"\x01"
      finally:
        path.unlink()
  except OSError:
    return False


def lesya_enabled():
  # Read just the known switch. Never execute the legacy script.
  try:
    with (Path.home() / ".claude/hooks/lesya_summary.py").open("rb") as script:
      return re.findall(rb"^LESYA_SUMMARY_ENABLED\s*=\s*(True|False)\s*$", script.read(65536), re.M) == [b"True"]
  except OSError:
    return False


def instructions(mode):
  labels = []
  if enabled(mode):
    labels.append(CHYTANKA)
  if mode == "claude-parallel" and lesya_enabled():
    labels.append(LESYA)
  text = ("Стан озвучування для цього запиту замінює попередні вказівки про голосові підсумки. "
          "Дай звичайну повну відповідь. ")
  if labels:
    text += ("Лише в кінці фінальної відповіді додай по одному окремому абзацу для кожної "
             "увімкненої мітки у вказаному порядку. Почни абзац з точної мітки, після неї "
             "напиши 1–3 короткі речення українською без Markdown, коду, шляхів і посилань. "
             "Розділяй абзаци порожнім рядком. Інші голосові підсумки пропусти. Увімкнені мітки:\n"
             + "\n".join(labels))
  else:
    text += "Озвучування вимкнене. Не додавай жодних абзаців чи міток голосового підсумку."
  return {"hookSpecificOutput": {"hookEventName": "UserPromptSubmit", "additionalContext": text}}


def inside_fence(text):
  # True when a Markdown code block is still open at the end of the text.
  opened = ""
  for line in text.split("\n"):
    match = re.match(r" {0,3}(`{3,}(?=[^`]*$)|~{3,})(.*)$", line)
    if not match:
      continue
    fence, rest = match.groups()
    if not opened:
      opened = fence
    elif fence[0] == opened[0] and len(fence) >= len(opened) and not rest.strip(" \t"):
      opened = ""
  return opened != ""


def paragraph_text(reply, mode):
  reply = re.sub(r"\r\n?", "\n", reply)
  paragraphs = re.split(r"\n\s*\n", reply.rstrip())
  label = LESYA if mode in ("claude", "claude-lesya") else CHYTANKA
  if label == CHYTANKA and LESYA in reply:
    # Lesya speaks the entire suffix. It must be last, after Chytanka.
    if mode != "claude-parallel" or reply.count(LESYA) != 1 or not paragraphs[-1].startswith(LESYA):
      return ""
    paragraphs.pop()
  if not paragraphs or not paragraphs[-1].startswith(label):
    return ""
  if reply.count(label) != 1 or "```" in paragraphs[-1] or "~~~" in paragraphs[-1]:
    return ""
  if inside_fence(reply[:reply.index(label)]):
    return ""
  return paragraphs[-1][len(label):]


def deliver(event, mode):
  if not isinstance(event, dict) or event.get("hook_event_name") != "Stop":
    return
  reply = event.get("last_assistant_message")
  session = event.get("session_id")
  if not isinstance(reply, str) or not isinstance(session, str) or not session:
    return
  if mode in ("codex", "pi"):
    turn = event.get("turn_id")
    if not isinstance(turn, str) or not turn:
      return
  else:
    turn = reply
  body = paragraph_text(reply, mode)
  text = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", body)
  text = re.sub(r"https?://\S+|`[^`]*`", "", text)
  text = " ".join(text.translate(str.maketrans("", "", "*_#>|")).split())[:600]
  if not text:
    return
  key = bytes([source(mode)]) + hashlib.sha256((session + "\0" + turn).encode()).digest()
  # Darwin limits local datagrams to 2048 bytes. Drop a partial final UTF-8 scalar.
  body = text.encode()[:2015].decode(errors="ignore").encode()
  with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as client:
    client.setblocking(False)
    client.sendto(key + body, str(endpoint()))


if __name__ == "__main__":
  mode = sys.argv[1] if len(sys.argv) == 2 else ""
  output = {} if mode.startswith("codex") else None
  try:
    event = json.load(sys.stdin)
    if mode in ("claude-parallel-prompt", "claude-summary-prompt", "codex-prompt", "pi-prompt"):
      if isinstance(event, dict) and event.get("hook_event_name") == "UserPromptSubmit":
        output = instructions(mode[:-7])
    elif mode in ("claude", "claude-lesya", "claude-parallel", "claude-summary", "codex", "pi"):
      deliver(event, mode)
  except (ValueError, OSError, RecursionError):
    pass
  if output is not None:
    print(json.dumps(output))
