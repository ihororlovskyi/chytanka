"""Claude Code, Codex CLI and Pi summary adapter. Never start an app, run a shell or open a transcript."""
import ctypes
import errno
import hashlib
import json
import os
from pathlib import Path
import re
import socket
import stat
import subprocess
import sys
import time


LESYA = "Підсумок для Лесі:"
# One sign that a terminal draws as the figure of the app icon with the font ChytankaSymbols.ttf.
MARK = "♆"
# The label before the mark. Open sessions and permanent instructions of the user still have it.
CHYTANKA = "Підсумок для Читанки:"


def endpoint():
  directory = Path.home() / ".chytanka"
  info = directory.lstat()
  if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
    raise PermissionError()
  return directory / "agent.sock"


def send(client, data, target):
  # Several agents finishing at once can fill the app's receive buffer for a moment.
  # Wait for it, but well within the 800 ms the Pi extension allows. The app's 1 MiB buffer
  # holds about 500 full messages, so giving up means it has stopped reading altogether.
  deadline = time.monotonic() + 0.4
  while True:
    try:
      client.sendto(data, target)
      return
    except OSError as error:
      if error.errno not in (errno.ENOBUFS, errno.EAGAIN) or time.monotonic() > deadline:
        raise
      time.sleep(0.01)


def source(mode):
  return {"codex": 2, "pi": 3, "review": 4}.get(mode, 1)


def enabled(mode):
  # Ask the running app. The prompt and reply never travel over this channel.
  try:
    server = endpoint()
    path = server.parent / ("q" + os.urandom(6).hex())
    with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as client:
      client.settimeout(0.3)
      client.bind(str(path))
      try:
        send(client, bytes([source(mode)]), str(server))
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


# Options of Codex before its command that take a value.
CODEX_VALUES = {"-c", "--config", "--enable", "--disable", "--remote", "--remote-auth-token-env", "--env", "-i",
                "--image", "-m", "--model", "--local-provider", "-p", "--profile", "-s", "--sandbox", "-C", "--cd",
                "--add-dir", "-a", "--ask-for-approval"}


def codex_command(arguments):
  """The first argument that is neither an option nor its value: a command, or the prompt of the user."""
  arguments = iter(arguments)
  for argument in arguments:
    if not argument.startswith("-"):
      return argument
    if argument in CODEX_VALUES:
      next(arguments, None)
  return None


def process_arguments(pid):
  # The output of ps does not show where an argument with spaces ends.
  libc = ctypes.CDLL(None)
  name, size = (ctypes.c_int * 3)(1, 49, pid), ctypes.c_size_t(0)  # CTL_KERN, KERN_PROCARGS2
  if libc.sysctl(name, 3, None, ctypes.byref(size), None, 0):
    return []
  data = ctypes.create_string_buffer(size.value)
  if libc.sysctl(name, 3, data, ctypes.byref(size), None, 0):
    return []
  # The number of arguments, the path of the program, zeros, then the arguments and the environment.
  count = int.from_bytes(data.raw[:4], sys.byteorder)
  rest = data.raw[4:size.value].partition(b"\0")[2].lstrip(b"\0")
  return [os.fsdecode(argument) for argument in rest.split(b"\0")[:count]]


def runs_codex_exec():
  # The agent that starts "codex exec" may clear the environment, but not the command line.
  pid = os.getppid()
  try:
    # Codex starts the hook itself or through a shell.
    for _ in range(2):
      arguments = process_arguments(pid)
      if arguments and os.path.basename(arguments[0]) == "codex":
        return codex_command(arguments[1:]) in ("exec", "e", "review")
      pid = int(subprocess.run(["/bin/ps", "-o", "ppid=", "-p", str(pid)], capture_output=True, timeout=1).stdout)
  except (OSError, ValueError, AttributeError, subprocess.SubprocessError):
    pass
  return False


def is_review(event, mode):
  """True for a status that a review script sends in the name of an agent: the start, the result, what was accepted.
  A hook of Claude Code and Codex always names the folder. The extension of Pi does not, but it never sends prompt_id."""
  return "prompt_id" in event if mode == "pi" else not isinstance(event.get("cwd"), str)


def by_user(mode):
  """False for a session that an agent or a program started, such as a reviewer. Only the user's own are read."""
  if source(mode) == 1:
    # "claude -p" and the Agent SDK. Claude Code sets it for its hooks in every session.
    return not os.environ.get("CLAUDE_CODE_ENTRYPOINT", "").startswith("sdk")
  if source(mode) == 2:
    # Commands that Claude Code or Codex run get these names, a terminal of the user has none.
    return not any(name in os.environ for name in ("CLAUDECODE", "CODEX_THREAD_ID")) and not runs_codex_exec()
  # The extension of Pi asks nothing in such a session.
  return True


def instructions(mode, mark=True):
  own = MARK if mark else CHYTANKA
  labels = []
  own_session = by_user(mode)
  if own_session and enabled(mode):
    labels.append(own)
  if own_session and mode == "claude-parallel" and lesya_enabled():
    labels.append(LESYA)
  text = ("Стан озвучування для цього запиту замінює попередні вказівки про голосові підсумки. "
          "Дай звичайну повну відповідь. ")
  if labels:
    text += ("Лише в кінці фінальної відповіді постав роздільник: порожній рядок, рядок --- і ще "
             "один порожній рядок. Після нього додай по одному окремому абзацу для кожної "
             "увімкненої мітки у вказаному порядку. Почни абзац із точної мітки на самому початку "
             "рядка. Після мітки зі словами перейди на наступний рядок, без порожнього між ними. "
             "Напиши 1–3 короткі речення українською без Markdown, коду, шляхів і посилань. "
             "Розділяй абзаци порожнім рядком. Інші голосові підсумки пропусти. ")
    if own in labels:
      # Summaries of several agents play in a row. The agent knows what its reply is about,
      # while the session folder may belong to another repository.
      text += ("Абзац для Читанки почни окремим коротким реченням понад ці 1–3: лише назва "
               "репозиторію, про який розповідаєш, кирилицею, як її вимовляють. Якщо відповідь "
               "не про репозиторій, пропусти це речення. ")
      if mark:
        text += (MARK + " - це мітка Читанки, вона замінює мітку «" + CHYTANKA + "». Після неї постав "
                 "один пробіл і пиши в тому самому рядку. Більше ніде не починай рядок із цього знака. ")
    text += "Увімкнені мітки:\n" + "\n".join(labels)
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


def starts(text, mark):
  """Where lines start with the mark. Elsewhere it is an ordinary sign of the answer."""
  return [match.start() for match in re.finditer("^" + mark, text, re.M)]


def paragraph_text(reply, mode):
  reply = re.sub(r"\r\n?", "\n", reply)
  # The divider before the summary belongs to no paragraph, even without blank lines around it.
  reply = re.sub(r"(?m)^-{3,}[ \t]*$", "", reply)
  paragraphs = re.split(r"\n\s*\n", reply.rstrip())
  # Some replies put the label in a paragraph of its own. It belongs to the next one.
  for index in reversed(range(len(paragraphs) - 1)):
    if paragraphs[index].strip() in (LESYA, CHYTANKA, MARK):
      paragraphs[index:index + 2] = [paragraphs[index].strip() + " " + paragraphs[index + 1]]
  label = LESYA if mode in ("claude", "claude-lesya") else CHYTANKA
  if label == CHYTANKA and LESYA in reply:
    # Lesya speaks the entire suffix. It must be last, after Chytanka.
    if mode != "claude-parallel" or reply.count(LESYA) != 1 or not paragraphs[-1].startswith(LESYA):
      return ""
    paragraphs.pop()
  if label == CHYTANKA and paragraphs and paragraphs[-1].startswith(MARK):
    label = MARK
  if not paragraphs or not paragraphs[-1].startswith(label):
    return ""
  places = starts(reply, MARK) if label == MARK else [reply.index(label)] * reply.count(label)
  if len(places) != 1 or "```" in paragraphs[-1] or "~~~" in paragraphs[-1]:
    return ""
  if inside_fence(reply[:places[0]]):
    return ""
  body = paragraphs[-1][len(label):]
  # Some replies write both the mark and the old label.
  return body.strip().removeprefix(CHYTANKA) if label == MARK else body


def notify_unread(mode):
  # Two bytes without any text: the app logs that a marked summary could not be read.
  with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as client:
    client.setblocking(False)
    send(client, bytes([source(mode), 0]), str(endpoint()))


def session_key(session, mode):
  # Stays the same for the whole session, so the app can give it its own voice.
  return bytes([source(mode)]) + hashlib.sha256(session.encode()).digest()[:8]


def identity(event, mode, key):
  # Lets the reading log of the app name the command that opens this session again. The key is
  # that of the summary, so two summaries that arrive together keep their own folders.
  session = event["session_id"]
  # Claude Code finds a session only from the project it began in, and the session can change its folder.
  folder = os.environ.get("CLAUDE_PROJECT_DIR") if source(mode) == 1 else None
  folder = folder or event.get("cwd")
  if not isinstance(folder, str):
    try:
      folder = os.getcwd()
    except OSError:
      folder = ""
  data = bytes([key[0] | 0x80]) + key[1:] + session.encode()
  full = data + b"\0" + os.fsencode(folder)
  return full if len(full) <= 2048 else data[:2048]


def notify_ended(event, mode):
  # Only the hash of the session: its voice is free for another one.
  if not isinstance(event, dict) or event.get("hook_event_name") != "SessionEnd":
    return
  session = event.get("session_id")
  if not isinstance(session, str) or not session:
    return
  with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as client:
    client.setblocking(False)
    send(client, session_key(session, mode), str(endpoint()))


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
    # Claude Code has no turn id. Its prompt_id keeps equal replies to two prompts apart. A
    # version too old to send one still treats an equal reply within a minute as a repeat.
    turn = str(event.get("prompt_id") or "") + "\0" + reply
  review = is_review(event, mode)
  if not review and not by_user(mode):
    return
  body = paragraph_text(reply, mode)
  if review:
    # A switch of its own in the app, so the sessions of that agent stay as they are.
    mode = "review"
  text = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", body)
  text = re.sub(r"https?://\S+|`[^`]*`", "", text)
  text = " ".join(text.translate(str.maketrans("", "", "*_#>|" + MARK)).split())[:600]
  if not text:
    lesya = mode in ("claude", "claude-lesya")
    if (LESYA if lesya else CHYTANKA) in reply or not lesya and starts(reply, MARK):
      notify_unread(mode)
    return
  key = (session_key(session, mode)
         + hashlib.sha256((session + "\0" + turn).encode()).digest()[:24])
  # Darwin limits local datagrams to 2048 bytes. Drop a partial final UTF-8 scalar.
  body = text.encode()[:2015].decode(errors="ignore").encode()
  with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as client:
    client.setblocking(False)
    if not review:
      send(client, identity(event, mode, key), str(endpoint()))
    send(client, key + body, str(endpoint()))


if __name__ == "__main__":
  mode = sys.argv[1] if len(sys.argv) == 2 else ""
  output = {} if mode.startswith("codex") else None
  try:
    event = json.load(sys.stdin)
    if mode in ("claude-parallel-prompt", "claude-summary-prompt", "codex-prompt", "pi-prompt"):
      if isinstance(event, dict) and event.get("hook_event_name") == "UserPromptSubmit":
        # A Pi extension connected before the mark knows only the old label and does not say "mark".
        output = instructions(mode[:-7], mode != "pi-prompt" or event.get("mark") is True)
    elif mode in ("claude-parallel-end", "claude-summary-end", "codex-end", "pi-end"):
      notify_ended(event, mode[:-4])
    elif mode in ("claude", "claude-lesya", "claude-parallel", "claude-summary", "codex", "pi"):
      deliver(event, mode)
  except (ValueError, OSError, RecursionError):
    pass
  if output is not None:
    print(json.dumps(output))
