#!/usr/bin/env python3
"""Tests a released Chytanka and a candidate in the macOS VM apps-shared, away from the Mac you work on.

  scripts/test-vm.py                      the released version, then the current commit as an update to it
  scripts/test-vm.py --candidate FILE     the same with a built Chytanka.app or its ZIP
  scripts/test-vm.py identity             once: a certificate that signs test copies for the VM and nothing else
  scripts/test-vm.py prepare --candidate REF
                                          once: you allow Accessibility in the VM for that certificate

The earlier version in the VM goes first, and the candidate stays there. Needs Tart and `scripts/vm-test.sh setup`. Results go to
build/vm/<time>-functional. Exit code: 0 everything passed, 1 a check failed, 2 nothing was started, 3 nothing failed but some
checks could not run.
"""
import argparse
import json
import os
from pathlib import Path
import plistlib
import re
import signal
import subprocess
import sys
import time

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent / "vm"))
import shared  # noqa: E402
import signing  # noqa: E402
import vmtest  # noqa: E402
from sound import heard  # noqa: E402
from tartvm import GUEST_DIR, Failed, NotApplicable, Refused, Skipped  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
APP = "/Applications/Chytanka.app"
BUNDLE = "com.ihororlovskyi.chytanka"
CASK = "ihororlovskyi/tap/chytanka"
GATEKEEPER = "com.apple.coreservices.uiagent"
PERMISSION = "com.apple.accessibility.universalAccessAuthWarn"
ESCAPE, KEY_A = 53, 0
SHORT = "Перевірка номер {}. Синтетичний текст."
LONG = ("Перевірка номер {}. Це синтетичний текст без приватних даних. Він навмисно довгий, щоб під час читання "
        "встигнути натиснути клавішу. Третє речення теж спокійне і довге, воно нічого не означає.")
# For checks that interrupt the reading: a busy Mac can need many seconds between two steps. The adapter takes 600 signs.
ENDLESS = LONG + " Далі йде ще кілька таких самих речень." * 9
# Sentences to recognize in the recorded sound. The last one is never given to the app.
SPOKEN = ["Синя чашка стоїть на столі біля вікна.", "Завтра ми поїдемо потягом до моря."]
PAGE = "Моя сестра вирощує помідори за старим парканом."
SUMMARIES = ["Перша група туристів уже повернулася додому.", "Нову бібліотеку відкриють наприкінці серпня."]
# VoicePoolSettings.sample of the app.
SAMPLE = "Це Читанка, перевірки пройшли, збірка готова."
UNSPOKEN = "Старий годинник давно не показує час."
# Sends replies through the adapter of the installed app, the way the hook of Claude Code does.
SENDER = '''import json, subprocess, sys
for number, text in json.load(sys.stdin):
  event = {"hook_event_name": "Stop", "session_id": "vm-%s" % number, "prompt_id": str(number), "cwd": "/tmp",
           "last_assistant_message": "Готово.\\n\\n♆ " + text}
  subprocess.run(["/usr/bin/python3", "/Applications/Chytanka.app/Contents/Resources/agent-stop.py", "claude-parallel"],
                 input=json.dumps(event).encode(), check=True)
'''


class Chytanka:
  """The installed app as its user sees it."""

  def __init__(self, vm):
    self.vm = vm
    self.sent = 0

  def info(self):
    return plistlib.loads(self.vm.run(f"plutil -convert xml1 -o - {APP}/Contents/Info.plist").stdout)

  def version(self):
    info = self.info()
    return "v" + info["CFBundleShortVersionString"] + ("-" + info["AppPrerelease"] if "AppPrerelease" in info else "")

  def running(self):
    return self.vm.run("pgrep -x chytanka", check=False).returncode == 0

  def mark(self):
    """A moment of the guest clock: later log lines belong to the check that took it."""
    time.sleep(1.1)
    return self.vm.run("date '+%Y-%m-%d %H:%M:%S'").text

  def log(self, since=None):
    window = f"--start '{since}'" if since else "--last 10m"
    lines = self.vm.run(f"/usr/bin/log show {window} --info --style ndjson "
                        f"--predicate 'subsystem == \"{BUNDLE}\"'", timeout=90).stdout.decode().splitlines()
    return [json.loads(line)["eventMessage"] for line in lines if '"eventMessage"' in line]

  def wait_log(self, since, pattern, seconds=30):
    return self.vm.wait_for(f"log line {pattern}", lambda: next(
      (line for line in self.log(since) if re.search(pattern, line)), None), seconds)

  def status(self):
    item = self.vm.element(BUNDLE, "AXMenuBarItem", "")
    return item.get("label", "") if item else ""

  def wait_status(self, expected, seconds=15):
    self.vm.wait_for(f"menu bar icon says {expected}", lambda: self.status() == expected, seconds)

  def menu(self, item):
    self.vm.press(BUNDLE, "AXMenuBarItem", "")
    self.vm.press(BUNDLE, "AXMenuItem", item)

  def settings(self, tab):
    if not self.vm.element(BUNDLE, "AXButton", "General"):
      self.menu("Settings…")
    self.vm.press(BUNDLE, "AXButton", tab)
    time.sleep(0.8)

  def settings_with(self, role, name):
    """The tab of a control is not the same in every version."""
    for tab in ("General", "Voices"):
      self.settings(tab)
      found = self.vm.element(BUNDLE, role, name)
      if found:
        return found
    raise Failed(f"No {role} \"{name}\" in Settings")

  def set_switch(self, tab, role, name, on):
    self.settings(tab)
    value = "1" if on else "0"
    if self.vm.wait_element(BUNDLE, role, name).get("value") != value:
      self.vm.press(BUNDLE, role, name)
    self.vm.wait_for(f"{name} is {value}", lambda: self.vm.element(BUNDLE, role, name).get("value") == value)

  def send(self, texts):
    script = self.vm.write("send.py", SENDER)
    replies = []
    for text in texts:
      self.sent += 1
      replies.append([self.sent + int(time.time()), text.format(self.sent)])
    self.vm.run(f"/usr/bin/python3 {script}", stdin=json.dumps(replies).encode())

  def quit(self):
    if self.running():
      self.menu("Quit Chytanka")
      self.vm.wait_for("the app quits", lambda: not self.running())

  def close_alert(self, button):
    self.vm.press(BUNDLE, "AXButton", button)


def dismiss_permission(vm):
  if vm.element(PERMISSION, "AXButton", "Deny"):
    vm.press(PERMISSION, "AXButton", "Deny")


# Checks of one installed version


def check_version(vm, app, facts, key, expected=None):
  info = app.info()
  facts[key + " version"], facts[key + " commit"] = app.version(), info.get("AppCommit", "unknown")
  if expected and not expected.startswith(info.get("AppCommit", "-")):
    raise Failed(f"commit {info.get('AppCommit')} installed, {expected} expected")
  return f"{app.version()}, commit {info.get('AppCommit')}"


def check_signature(vm):
  vm.run(f"codesign --verify --deep --strict {APP}")
  details = vm.run(f"codesign -dvv {APP}").text
  quarantine = vm.run(f"xattr -p com.apple.quarantine {APP}", check=False)
  if quarantine.returncode:
    raise Failed("Homebrew left no quarantine mark, so Gatekeeper would not look at the app")
  accepted = vm.run(f"spctl -a -t exec {APP}", check=False).returncode == 0
  kind = "ad-hoc" if "Signature=adhoc" in details else "certificate"
  return f"seal intact, {kind} signature, Gatekeeper {'accepts' if accepted else 'rejects (not notarized)'}"


def check_blocked(vm, app):
  if vm.run("spctl --status").text != "assessments enabled":
    raise Failed("Gatekeeper is off in the VM")
  opening = vm.background(f"open {APP}")
  try:
    button = vm.wait_for("the warning or the app", lambda: next(
      (name for name in ("OK", "Cancel") if vm.element(GATEKEEPER, "AXButton", name)), vmtest.shown(vm) and "none"), 30)
    if button != "none":
      vm.press(GATEKEEPER, "AXButton", button)
    opening.communicate(timeout=30)
  finally:
    opening.kill()
  if button != "OK":
    vmtest.App(vm).quit()
    dismiss_permission(vm)
    raise NotApplicable("macOS remembers that this build was opened in the VM before, so it does not stop it")
  if app.running():
    raise Failed("The app started although Gatekeeper showed its warning")
  return "a plain open is stopped with a warning"


def check_permission_request(vm, app, since):
  if app.wait_log(since, "launched, accessibility trusted").endswith("true"):
    raise Skipped("macOS allows this signature since an earlier `prepare`, so it asks nothing")
  vm.wait_element(PERMISSION, "AXButton", "Open System Settings")
  vm.screenshot("permission-request")
  dismiss_permission(vm)
  return "macOS asks for Accessibility, the app knows that it has none"


def check_hot_key_without_permission(vm, app):
  since = app.mark()
  vm.ui("key", ESCAPE, "control")
  app.wait_log(since, "read requested without accessibility permission")
  vm.wait_element(BUNDLE, "AXStaticText", "Chytanka needs Accessibility permission")
  app.close_alert("Cancel")
  return "Control-Escape reaches the app, which explains the missing permission"


def check_voice(vm, app, recording):
  value = app.settings_with("AXPopUpButton", "Voice").get("value")
  if value != "Lesya":
    raise Failed(f"voice {value} instead of Lesya")
  app.settings("Voices")
  if vm.wait_element(BUNDLE, "AXCheckBox", "Marin, Include in random selection").get("enabled") != "0":
    raise Failed("an OpenAI voice can be chosen without a key")

  def play():
    vm.press(BUNDLE, "AXButton", "Lesya, Play Sample")
    vm.wait_element(BUNDLE, "AXButton", "Lesya, Stop Sample", 10)
    vm.wait_element(BUNDLE, "AXButton", "Lesya, Play Sample", 30)
  if recording:
    proof = heard(vm, recording, play, [SAMPLE], [UNSPOKEN])
  else:
    play()
    proof = "played to the end, its sound is not compared here"
  return f"Lesya is the voice, its sample {proof}, cloud voices wait for a key"


def shown_speed(vm, app):
  shown = app.settings_with("AXSlider", "Reading Speed").get("shown", "")
  if not re.fullmatch(r"\d+\s?%", shown):
    raise Failed(f"the slider shows \"{shown}\" instead of percent")
  return int(shown.rstrip("% \u00a0"))


def check_speed(vm, app):
  before = shown_speed(vm, app)
  vm.ui("increment", BUNDLE, "AXSlider", "Reading Speed")
  after = vm.wait_for("a higher speed", lambda: max(shown_speed(vm, app), before) - before) + before
  kept = int(saved(vm, "chytanka.speed"))
  if kept != after:
    raise Failed(f"Settings show {after} %, saved {kept} %")
  return f"{before} % to {after} %, shown and saved"


def saved(vm, key):
  return vm.run(f"defaults read {BUNDLE} {key}").text


def check_queue(vm, app, sound):
  """With sound at the normal speed only: the pattern of a sentence is recorded at that speed."""
  app.set_switch("Agents", "AXButton", "Agent Summaries", True)
  app.set_switch("Agents", "AXCheckBox", "Claude Code, Read Summaries", True)

  def read():
    since = app.mark()
    app.send(SUMMARIES)
    app.wait_status("Chytanka is reading")
    vm.screenshot("reading")
    vm.wait_for("both summaries end", lambda: sum("end " in line for line in app.log(since)) == 2, 60)
    events = [re.sub(r"summary \d+ claude ", "", line) for line in app.log(since) if line.startswith("summary")]
    if events != ["start", "end finished"] * 2:
      raise Failed(f"events: {events}")
    app.wait_status("Chytanka")
  if not sound:
    read()
    return "two summaries read one after another, each to the end"
  return "two summaries in order, " + heard(vm, "queue", read, SUMMARIES, [UNSPOKEN])


def check_pause(vm, app):
  since = app.mark()
  app.send([LONG])
  app.wait_status("Chytanka is reading")
  vm.ui("key", ESCAPE)
  app.wait_status("Paused")
  time.sleep(3)
  if app.status() != "Paused":
    raise Failed("the pause did not hold")
  vm.ui("key", ESCAPE)
  app.wait_status("Chytanka is reading")
  app.wait_log(since, "end finished", 60)
  return "Escape pauses, Escape again goes on to the end"


def check_stop(vm, app, stop):
  since = app.mark()
  app.send([ENDLESS, ENDLESS])
  app.wait_status("Chytanka is reading")
  vm.wait_for("the second summary waits", lambda: any("start" in line for line in app.log(since)))
  time.sleep(1)
  stop()
  if any("end finished" in line for line in app.log(since)):
    raise Failed("the guest was too slow: the first summary ended before the stop")
  app.wait_status("Chytanka")
  vm.wait_for("both summaries stop", lambda: sum("end stopped" in line for line in app.log(since)) == 2)
  return "the current summary stops and the waiting one is dropped"


def check_enabled(vm, app):
  app.set_switch("General", "AXCheckBox", "Enabled", False)
  since = app.mark()
  app.send([SHORT])
  time.sleep(4)
  events = [line for line in app.log(since) if "start" in line]
  status = app.status()
  app.set_switch("General", "AXCheckBox", "Enabled", True)
  if events or status != "Chytanka is off":
    raise Failed(f"icon says {status}, events: {events}")
  return "nothing is read while the app is off"


def keeps_log(app):
  """v0.0.13 brings the reading log, and with it copies and clears a selection."""
  return tuple(map(int, app.info()["CFBundleShortVersionString"].split("."))) >= (0, 0, 13)


def check_reading_log(vm, app):
  file = "$HOME/Library/Logs/Chytanka/reading.log"
  if vm.run(f"test -f {file}", check=False).returncode:
    if not keeps_log(app):
      raise NotApplicable("this version keeps no reading log")
    raise Failed("the app wrote no reading log")
  text = vm.run(f"cat {file}").stdout.decode()
  if any(part in text for part in (*SUMMARIES, "Синтетичний", "синтетичний")):
    raise Failed("the log holds the text that was read")
  if "characters" not in text:
    raise Failed("the log has no reading")
  mode = vm.run(f"stat -f %Lp {file}").text
  if mode != "600":
    raise Failed(f"mode {mode}")
  return f"{len(text.splitlines())} readings, no text, only the user can read the file"


def check_updates(vm, app, message):
  app.menu("Check for Updates…")
  vm.wait_element(BUNDLE, "AXStaticText", message, 30)
  return message


def check_persistence(vm, app):
  """Launch at Login and the settings after a real restart."""
  try:
    app.set_switch("General", "AXCheckBox", "Launch at Login", True)
  finally:
    vmtest.login_approved(vm, BUNDLE)
  speed = saved(vm, "chytanka.speed")
  since = app.mark()
  vm.reboot()
  vm.wait_for("the app starts at login", app.running, 60)
  app.wait_log(since, "launched, accessibility trusted", 60)
  time.sleep(3)
  dismiss_permission(vm)
  shown = shown_speed(vm, app)
  app.settings("Agents")
  agent = vm.element(BUNDLE, "AXCheckBox", "Claude Code, Read Summaries")
  app.settings("General")
  login = vm.element(BUNDLE, "AXCheckBox", "Launch at Login")
  if (saved(vm, "chytanka.speed"), str(shown), agent["value"], login["value"]) != (speed, speed, "1", "1"):
    raise Failed(f"speed {shown} instead of {speed}, Claude Code {agent['value']}, Launch at Login {login['value']}")
  return f"the app is back after a restart, speed {speed} %, the agent and Launch at Login are still on"


def common_checks(report, vm, app, key, update_message, opened):
  def check(name, title, body, needs=()):
    report.check(f"{key}-{name}", f"{key}: {title}", body, (opened, *needs))
  check("hot-key", "Control-Escape without the permission", lambda: check_hot_key_without_permission(vm, app), [f"{key}-permission"])
  check("voice", "voice and its sample", lambda: check_voice(vm, app, "sample" if key == "stable" else None))
  # The stable version starts at the normal speed. The candidate keeps the changed one, its sound is checked later.
  check("queue", "queue of agent summaries", lambda: check_queue(vm, app, key == "stable"))
  check("speed", "reading speed", lambda: check_speed(vm, app))
  check("pause", "Escape pauses and resumes", lambda: check_pause(vm, app), [f"{key}-queue"])
  check("stop-menu", "Stop in the menu", lambda: check_stop(vm, app, lambda: app.menu("Stop")), [f"{key}-queue"])
  check("stop-key", "Control-Escape stops", lambda: check_stop(
    vm, app, lambda: vm.ui("key", ESCAPE, "control")), [f"{key}-queue"])
  check("enabled", "Enabled switch", lambda: check_enabled(vm, app), [f"{key}-queue"])
  check("log", "reading log without the text", lambda: check_reading_log(vm, app), [f"{key}-queue"])
  check("updates", "Check for Updates", lambda: check_updates(vm, app, update_message))


# The whole life of an installation


def upgrade(vm, app, archive, version):
  """The real brew upgrade: only the version, the sum and the address of the cask point at the candidate."""
  path = vm.put(archive, f"Chytanka-v{version}.zip")
  if app.info()["CFBundleShortVersionString"] == version:
    raise Skipped(f"the candidate has the released version {version}, brew would not update to it")
  cask = vm.run("echo $(brew --repository ihororlovskyi/tap)/Casks/chytanka.rb").text
  text = vm.run(f"cat {cask}").stdout.decode()
  digest = vm.run(f"shasum -a 256 {path}").text.split()[0]
  for field, value in (("version", version), ("sha256", digest), ("url", "file://" + path)):
    text, count = re.subn(rf'^  {field} ".*"$', f'  {field} "{value}"', text, flags=re.M)
    if count != 1:
      raise Failed(f"{count} lines of {field} in the cask")
  vm.run(f"cat > {cask}", stdin=text.encode())
  brew = vm.background(f"HOMEBREW_NO_AUTO_UPDATE=1 brew upgrade --cask {CASK}")
  try:
    # brew opens the app again and waits until the user answers Gatekeeper. A build that macOS knows from an earlier job has no warning.
    button = vm.wait_for("the warning or the end of brew", lambda: next(
      (name for name in ("OK", "Cancel") if vm.element(GATEKEEPER, "AXButton", name)), brew.poll() is not None and "none"), 120)
    if button != "none":
      vm.press(GATEKEEPER, "AXButton", button)
    output = brew.communicate(timeout=180)[0].decode()
  finally:
    brew.kill()
  if brew.returncode:
    raise Failed("brew upgrade: " + output[-1500:])
  vmtest.App(vm).quit()
  return "brew upgrade" + (", which waits at the Gatekeeper warning until the user closes it" if button != "none" else "")


def place(vm, app, archive, updated):
  """The candidate is there, whether or not brew sees a newer version in it. Its functions are tested either way."""
  if updated:
    return "by the update, for which brew checked the sum of the archive"
  vm.run("pkill -x chytanka", check=False)
  vm.wait_for("the app quits", lambda: not app.running())
  path = vm.put(archive, "candidate.zip")
  # The mark of a download, which brew sets too: Gatekeeper has to ask at the first open.
  vm.run(f"rm -rf {APP} && ditto -x -k {path} /Applications && xattr -w com.apple.quarantine '0081;00000000;Homebrew Cask;' {APP}")
  return "straight from its archive, without brew"


def check_kept(vm, before):
  after = plistlib.loads(vm.run(f"defaults export {BUNDLE} -").stdout)
  lost = {key: (value, after.get(key)) for key, value in before.items() if after.get(key) != value}
  if lost or not before:
    raise Failed(f"changed by the update: {lost}" if lost else "no settings before the update")
  return f"{len(before)} settings unchanged"


def uninstall(vm, app):
  output = vm.run(f"HOMEBREW_NO_AUTO_UPDATE=1 brew uninstall --zap --cask {CASK}", timeout=180).text
  if app.running() or vm.run(f"test -e {APP}", check=False).returncode == 0:
    raise Failed("the app is still there")
  # macOS keeps settings in memory and can forget them a moment after their file is gone.
  try:
    vm.wait_for("no settings", lambda: vm.run(f"defaults read {BUNDLE}", check=False).returncode, 10)
  except Failed:
    state = vm.run(f"ls -la ~/Library/Preferences/{BUNDLE}.plist; defaults read {BUNDLE}", check=False).text
    raise Failed(f"the settings are still there\n{state}\n{output}")
  left = vm.run("for f in ~/.chytanka ~/Library/Logs/Chytanka; do test -e $f && echo $f; done", check=False).text.split()
  return "app and settings removed" + (", left behind: " + ", ".join(left) if left else "")


def check_installer(vm, app, tag):
  """The other documented way: install.sh with the release before the latest one, update, uninstall. It asks macOS to forget
  Accessibility. Here that is only noted: a person gave it to the candidates in this VM, and it has to last for the next job."""
  script, asked = vm.put(ROOT / "install.sh", "install.sh"), f"{GUEST_DIR}/forget/asked"
  vm.run(f"rm -rf {GUEST_DIR}/forget && mkdir -p {GUEST_DIR}/forget")
  tool = vm.write("forget/tccutil", f'#!/bin/sh\necho "$@" >> {asked}\n')
  vm.run(f"chmod +x {tool}")
  installer = f"PATH={GUEST_DIR}/forget:$PATH sh {script}"
  vm.run(f"{installer} install {tag}", timeout=180)
  old = app.info()["CFBundleShortVersionString"]
  vm.run(f"{installer} update", timeout=180)
  new = app.info()["CFBundleShortVersionString"]
  vm.wait_for("the updated app runs", app.running)
  vm.run(f"rm -f {asked}; {installer} uninstall")
  if vm.run(f"cat {asked}", check=False).text != f"reset Accessibility {BUNDLE}":
    raise Failed("the uninstall does not ask macOS to forget Accessibility")
  if old == new or app.running() or vm.run(f"test -e {APP}", check=False).returncode == 0:
    raise Failed(f"{old} -> {new}, or the app is still there")
  return f"{old} -> {new}, then removed. That macOS forgets Accessibility was asked for, not done"


# Reading a selection, only with the permission a person gave to the test certificate in this VM


def allowed(vm):
  """Whether macOS has the permission for builds signed with the test certificate. Only reads its list."""
  question = f"select hex(csreq) from access where service = 'kTCCServiceAccessibility' and client = '{BUNDLE}' and auth_value = 2"
  rows = vm.run(f"sudo -n sqlite3 -readonly '/Library/Application Support/com.apple.TCC/TCC.db' \"{question}\"").text
  return signing.fingerprint().upper() in rows


def check_trusted(vm, app, info):
  if app.info() != info:
    raise Failed("the candidate was not installed")
  if not allowed(vm):
    raise Skipped("macOS has no Accessibility for the test certificate in this VM, and only a person may give it. "
                  "Once: scripts/test-vm.py prepare")
  vmtest.App(vm).quit()
  return launch_trusted(vm, app)


def launch_trusted(vm, app):
  since = app.mark()
  vm.run(f"open {APP}")
  line = app.wait_log(since, "launched, accessibility trusted")
  if not line.endswith("true"):
    raise Failed("the permission was lost: " + line)
  return line


def select_all(vm, target, file, role, expected=None):
  vm.run(f"open -a '{target}' {file}")
  vm.wait_element(target, role, "", 60)
  time.sleep(3)
  # Safari opens with the keyboard in the address field.
  vm.ui("click", target, role, "")
  vm.ui("key", KEY_A, "command")
  if expected:
    # From here on a selection that the app does not find is a fault of the app, not of a slow guest.
    vm.wait_for(f"the selection in {target}", lambda: vm.ui("selection", target, role, "").strip() == expected)


def read_selection(vm, app):
  since = app.mark()
  vm.ui("key", ESCAPE, "control")
  app.wait_status("Chytanka is reading")
  return since


def check_selection(vm, app, name="selection-text"):
  text = " ".join(SPOKEN)
  file = vm.write("selection.txt", text)

  def read():
    select_all(vm, "TextEdit", file, "AXTextArea", text)
    since = read_selection(vm, app)
    vm.screenshot(name + "-reading")
    app.wait_status("Chytanka", 40)
    app.wait_log(since, "selection via accessibility")
  return heard(vm, name, read, SPOKEN, [UNSPOKEN])


def check_after_selection(vm, app):
  """What the reading of check_selection left behind."""
  if not keeps_log(app):
    raise NotApplicable("this version neither copies nor clears a selection")
  text = " ".join(SPOKEN)
  if vm.ui("clipboard").strip() != text:
    raise Failed("the clipboard does not hold the selection")
  if vm.ui("selection", "TextEdit", "AXTextArea", "").strip():
    raise Failed("the selection was not cleared")
  last = vm.run("tail -1 $HOME/Library/Logs/Chytanka/reading.log").text
  if f"| {len(text)} characters" not in last:
    raise Failed("reading log: " + last)
  return "copied, selection cleared, one line in the reading log"


def check_browser_selection(vm, app):
  page = vm.write("page.html", f"<meta charset=utf-8><p>{PAGE}</p>")
  routes = []

  def read():
    select_all(vm, "Safari", page, "AXWebArea", PAGE)
    started = app.mark()
    try:
      since = read_selection(vm, app)
    except Failed as error:
      # Still a failure. This only tells a late copy from a lost one, for whoever looks for the cause.
      late = vm.ui("clipboard").strip() == PAGE
      kept = vm.ui("selection", "Safari", "AXWebArea", "").strip() == PAGE
      first = [line for line in app.log(started) if "select" in line]
      vm.ui("key", ESCAPE, "control")
      time.sleep(4)
      raise Failed(f"{error}; log: {first}; the text reached the clipboard later: {late}; still selected: {kept}; "
                   f"after a second press: {[line for line in app.log(started) if 'select' in line][len(first):]}")
    app.wait_status("Chytanka", 40)
    routes.append(app.wait_log(since, "selection via"))
  return heard(vm, "selection-browser", read, [PAGE], [UNSPOKEN]) + ", " + routes[-1]


def check_selection_keys(vm, app):
  text = ENDLESS.format("виділення")
  file = vm.write("long.txt", text)
  select_all(vm, "TextEdit", file, "AXTextArea", text)
  read_selection(vm, app)
  vm.ui("key", ESCAPE)
  app.wait_status("Paused")
  time.sleep(3)
  if app.status() != "Paused":
    raise Failed("the pause did not hold")
  vm.ui("key", ESCAPE)
  app.wait_status("Chytanka is reading")
  vm.ui("key", ESCAPE, "control")
  app.wait_status("Chytanka", 3)
  select_all(vm, "TextEdit", file, "AXTextArea", text)
  read_selection(vm, app)
  app.menu("Stop")
  app.wait_status("Chytanka", 3)
  return "Escape pauses and resumes, Control-Escape and Stop end the reading"


def check_selection_queue(vm, app):
  """Summaries that arrive during a selection wait for its end and then play in the order they came."""
  app.set_switch("Agents", "AXButton", "Agent Summaries", True)
  app.set_switch("Agents", "AXCheckBox", "Claude Code, Read Summaries", True)
  file = vm.write("selection.txt", " ".join(SPOKEN))

  def read():
    select_all(vm, "TextEdit", file, "AXTextArea", " ".join(SPOKEN))
    since = read_selection(vm, app)
    app.send(SUMMARIES)
    vm.wait_for("both summaries end", lambda: sum("end finished" in line for line in app.log(since)) == 2, 60)
  return heard(vm, "selection-queue", read, SPOKEN + SUMMARIES, [UNSPOKEN])


def check_no_selection(vm, app):
  select_all(vm, "TextEdit", vm.write("empty.txt", ""), "AXTextArea")
  since = app.mark()
  vm.ui("key", ESCAPE, "control")
  app.wait_log(since, "no selected text found")
  return "the app finds nothing to read"


def check_trust_after_restart(vm, app):
  vm.reboot()
  vmtest.App(vm).quit()
  return launch_trusted(vm, app) + ", " + check_selection(vm, app, "selection-restart")


def selection_checks(args, report, vm, app, info, archive, signed):
  """Needs the candidate signed for the test. It is the one that stays in the VM."""
  bodies = [
    ("trusted", "Accessibility for the test certificate", lambda: check_trusted(vm, app, info)),
    ("voice", "voice and its sample by sound", lambda: check_voice(vm, app, "selection-sample")),
    ("text", "reading a selection in TextEdit", lambda: check_selection(vm, app)),
    ("copy", "the selection is copied and cleared", lambda: check_after_selection(vm, app)),
    ("browser", "reading a selection in Safari", lambda: check_browser_selection(vm, app)),
    ("keys", "Escape, Control-Escape and Stop during a selection", lambda: check_selection_keys(vm, app)),
    ("queue", "summaries wait for the selection", lambda: check_selection_queue(vm, app)),
    ("none", "Control-Escape without a selection", lambda: check_no_selection(vm, app)),
    ("restart", "Accessibility and reading after a restart", lambda: check_trust_after_restart(vm, app)),
  ]
  reason = None if signed else "left out by --clean" if args.clean else "no test certificate. Once: scripts/test-vm.py identity, then prepare"

  def check(body):
    if reason:
      raise Skipped(reason)
    return body()

  vmtest.keep(report, vm, signed or archive)
  report.check("candidate-again", "candidate: installed again", lambda: put_back(vm, signed or archive), vmtest.ground())
  for name, title, body in bodies:
    report.check("selection-" + name, "candidate: " + title, lambda: check(body),
                 ["candidate-again"] if name == "trusted" else ["selection-text"] if name == "copy" else ["selection-trusted"])


def put_back(vm, archive):
  text = vmtest.put_back(vm, vmtest.App(vm), archive)
  dismiss_permission(vm)
  return text


# Commands


def build_candidate(source, work):
  """A ZIP of the candidate, its version and its commit. A ref is built from a clean clone, ad-hoc signed as a release."""
  path = Path(source)
  if path.suffix == ".zip" and path.is_file():
    archive = path.resolve()
  elif path.suffix == ".app" and path.is_dir():
    archive = work / "candidate.zip"
    subprocess.run(["ditto", "--norsrc", "-c", "-k", "--keepParent", str(path), str(archive)], check=True)
  else:
    found = subprocess.run(["git", "-C", str(ROOT), "rev-parse", "--verify", source + "^{commit}"], capture_output=True)
    if found.returncode:
      raise Refused(f"{source} is no app, no ZIP and no commit")
    clone = work / "source"
    subprocess.run(["git", "clone", "-q", "--no-checkout", str(ROOT), str(clone)], check=True)
    subprocess.run(["git", "-C", str(clone), "checkout", "-q", found.stdout.decode().strip()], check=True)
    print("Building the candidate", flush=True)
    result = subprocess.run([str(clone / "scripts/build-app.sh"), "--archive"], capture_output=True)
    if result.returncode:
      raise Refused("build-app.sh: " + result.stderr.decode()[-2000:])
    archive = Path(result.stdout.decode().splitlines()[-1])
  return archive, vmtest.extract(archive, work)


def test_copy(work):
  """The same candidate signed for the VM. It never leaves the folder of this run on the host."""
  app = work / "signed/Chytanka.app"
  subprocess.run(["ditto", str(work / "unpacked/Chytanka.app"), str(app)], check=True)
  try:
    signing.sign(app, BUNDLE)
  except signing.SigningError as reason:
    raise Refused(str(reason))
  archive = work / "signed.zip"
  subprocess.run(["ditto", "--norsrc", "-c", "-k", "--keepParent", str(app), str(archive)], check=True)
  return archive


def full_commit(short):
  result = subprocess.run(["git", "-C", str(ROOT), "rev-parse", "--verify", "-q", short + "^{commit}"], capture_output=True)
  return result.stdout.decode().strip() or short


def run(args, output, work):
  archive, info = build_candidate(args.candidate, work)
  signed = test_copy(work) if not args.clean and signing.exists() else None
  version = info["CFBundleShortVersionString"]
  harness = subprocess.check_output(["git", "-C", str(ROOT), "describe", "--always", "--dirty", "--abbrev=40", "--exclude=*"]).decode().strip()
  facts = {"test script commit": harness, "load of the host": " ".join(f"{value:.0f}" for value in os.getloadavg()),
           "candidate archive sha256": subprocess.check_output(["shasum", "-a", "256", str(archive)]).decode().split()[0]}
  if signed:
    facts["test certificate sha1"] = signing.fingerprint()
  with shared.session(args.wait, output, facts) as (vm, report):
    app = Chytanka(vm)
    report.on_failure = lambda: "\n".join(app.log())
    facts["SIP in the guest"] = vm.run("csrutil status").text.split(": ")[-1]
    vmtest.keep(report, vm, archive)
    vmtest.previous(report, vm, vmtest.App(vm))

    report.check("stable-install", "stable: install with Homebrew", lambda: vmtest.install_release(vm, vmtest.App(vm)), ["previous"])
    report.check("stable-version", "stable: version and commit", lambda: check_version(vm, app, facts, "stable"), ["stable-install"])
    report.check("stable-signature", "stable: signature", lambda: check_signature(vm), ["stable-install"])
    report.check("stable-gatekeeper", "stable: Gatekeeper stops the first open", lambda: check_blocked(vm, app), ["stable-install"])
    since = app.mark()
    report.check("stable-open", "stable: first open through Finder", lambda: vmtest.open_past_gatekeeper(vm, vmtest.App(vm)), ["stable-install"])
    report.check("stable-permission", "stable: request for Accessibility", lambda: check_permission_request(vm, app, since), ["stable-open"])
    dismiss_permission(vm)
    common_checks(report, vm, app, "stable", "Chytanka is up to date.", "stable-open")
    report.check("stable-restart", "stable: settings and Launch at Login after a restart",
                 lambda: check_persistence(vm, app), ["stable-queue", "stable-speed"])

    before = {}
    if report.result("stable-restart") == "passed":
      before = plistlib.loads(vm.run(f"defaults export {BUNDLE} -").stdout)
    report.check("candidate-update", "candidate: update with Homebrew", lambda: upgrade(vm, app, archive, version), ["stable-install"])
    report.check("candidate-install", "candidate: installed", lambda: place(
      vm, app, archive, report.result("candidate-update") == "passed"), ["stable-install"])
    commit = full_commit(info.get("AppCommit", "unknown"))
    facts["candidate full commit"] = commit
    report.check("candidate-version", "candidate: version and commit",
                 lambda: check_version(vm, app, facts, "candidate", commit), ["candidate-install"])
    report.check("candidate-signature", "candidate: signature", lambda: check_signature(vm), ["candidate-install"])
    report.check("candidate-settings", "candidate: settings kept by the update", lambda: check_kept(vm, before),
                 ["candidate-update", "stable-restart"])
    dismiss_permission(vm)
    since = app.mark()
    report.check("candidate-open", "candidate: first open through Finder", lambda: vmtest.open_past_gatekeeper(vm, vmtest.App(vm)), ["candidate-install"])
    report.check("candidate-permission", "candidate: request for Accessibility",
                 lambda: check_permission_request(vm, app, since), ["candidate-open"])
    dismiss_permission(vm)
    if report.result("candidate-open") == "passed":
      # A new ad-hoc signature is another app for macOS, so this can change without a fault of the candidate.
      app.settings("General")
      login = vm.element(BUNDLE, "AXCheckBox", "Launch at Login")
      facts["Launch at Login after the update"] = "on" if login and login["value"] == "1" else "off"
    newer = facts.get("stable version") != "v" + version
    common_checks(report, vm, app, "candidate", "This version is newer than the latest stable release." if newer else
                  "Chytanka is up to date.", "candidate-open")
    report.check("uninstall", "candidate: uninstall with Homebrew", lambda: uninstall(vm, app), ["candidate-install"])
    report.check("installer", "install.sh: install, update, uninstall", lambda: check_installer(vm, app, args.previous), ["uninstall"])
    selection_checks(args, report, vm, app, info, archive, signed)
  facts["finished"] = time.strftime("%Y-%m-%d %H:%M:%S %z")
  report.save()
  counts = report.counts()
  print(", ".join(f"{count} {name}" for name, count in counts.items()) + f"\n{output}/report.md")
  if counts["failed"]:
    return 1
  untested = report.untested() + vmtest.missing(report, ("others-before", "previous", "stays", "others"))
  if untested:
    print("NOT TESTED: " + ", ".join(untested))
    return 3
  return 0


def prepare(args, output, work):
  """A person allows Accessibility for the certificate, and macOS keeps that in the VM. The password is only ever typed by them."""
  build_candidate(args.candidate, work)
  args.candidate = str(test_copy(work))
  folder = work / "prepare"
  folder.mkdir()
  return vmtest.prepare(args, output, folder)


def main():
  parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
  parser.add_argument("command", nargs="?", choices=["run", "identity", "prepare"], default="run")
  parser.add_argument("--candidate", default="HEAD", help="a commit, a Chytanka.app or its ZIP")
  parser.add_argument("--wait", type=float, default=0, metavar="MINUTES", help="wait for the turn, and while another VM runs")
  parser.add_argument("--clean", action="store_true", help="without the test certificate, so without selections")
  parser.add_argument("--previous", default="0.0.11", help="an older release from which install.sh updates")
  args = parser.parse_args()
  if args.command == "identity":
    try:
      print("Created", signing.NAME, signing.create())
      return 0
    except signing.SigningError as reason:
      print(f"Not created: {reason}", file=sys.stderr)
      return 2
  signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
  return vmtest.job(*((prepare, args) if args.command == "prepare" else (run, args, "functional")))


if __name__ == "__main__":
  sys.exit(main())
