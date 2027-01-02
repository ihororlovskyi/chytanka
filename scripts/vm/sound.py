"""The sound of the guest: recorded inside the VM for the tests, and heard on this Mac when a person listens.

Tart has one switch for both directions: `--no-audio` takes the sound and the microphone away together. The tests keep it.
`open` needs the sound, so its VM is started without that switch, but as an app of its own: macOS then asks what tart.app may
do. Tart has no entitlement for the microphone, so macOS refuses it without a window. Started from a terminal, Tart would get
the microphone the terminal has.
"""
import json
import os
from pathlib import Path
import re
import subprocess
import time

from tartvm import Failed, GUEST_DIR, Refused, Skipped, VM, machines, tart_path

HELPER = "com.apple.Virtualization.VirtualMachine"
ALLOWED, DENIED = "2", "0"


class Damaged(Skipped):
  """The Mac was too busy to give the guest a whole sound, so the recording proves nothing."""


def helpers():
  """The processes that run VMs on this Mac."""
  return set(subprocess.run(["pgrep", "-f", HELPER + "$"], capture_output=True).stdout.decode().split())


def decisions(log, helper):
  """What macOS answered when this process asked for the microphone, from the log of tccd."""
  microphone, own, answers = set(), set(), []
  for line in log.splitlines():
    found = re.search(r"msgID=([\d.]+)", line)
    if not found:
      continue
    message = found.group(1)
    if "AUTHREQ_CTX" in line and "kTCCServiceMicrophone" in line:
      microphone.add(message)
    elif "AUTHREQ_ATTRIBUTION" in line and f"identifier={HELPER}, pid={helper}," in line:
      own.add(message)
    elif "AUTHREQ_RESULT" in line and message in microphone & own:
      answers.append(re.search(r"authValue=(\d+)", line).group(1))
  return answers


def may_ask_for_microphone(app):
  """Without this entitlement macOS refuses the microphone to every VM of this Tart, from its first moment on."""
  result = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", str(app)], capture_output=True)
  return result.returncode != 0 or not result.stdout or b"com.apple.security.device.audio-input" in result.stdout


class SoundVM(VM):
  """A VM a person can hear. It stops when macOS lets it use the microphone, or does not say that it refuses."""

  by_macos = True

  def launch(self, options):
    app = Path(tart_path()).resolve().parents[2]
    if app.suffix != ".app":
      raise Refused(f"sound needs tart.app, and {tart_path()} is not inside one")
    if may_ask_for_microphone(app):
      raise Refused("this Tart may ask for the microphone of the Mac, or does not say what it may, so no VM with sound was started")
    home = ["--env", "TART_HOME=" + os.environ["TART_HOME"]] if "TART_HOME" in os.environ else []
    before, self.since = helpers(), time.strftime("%Y-%m-%d %H:%M:%S")
    subprocess.run(["open", "-n", "-a", str(app), *home, "--args", "run", *(item for item in options if item != "--no-audio"), self.name],
                   check=True)
    deadline = time.monotonic() + 60
    while self.stopped() or not helpers() - before:
      if time.monotonic() > deadline:
        raise Refused("the VM did not start")
      time.sleep(1)
    new = helpers() - before
    if len(new) != 1:
      raise Refused("another VM started at the same moment, so macOS cannot be asked about this one. Try again")
    self.helper = new.pop()

  def stopped(self):
    return machines().get(self.name, {}).get("State") != "running"

  def start(self):
    super().start()
    self.refuse_microphone()

  def refuse_microphone(self):
    # The first sound makes macOS decide. Nobody has to hear it.
    volume = self.run("osascript -e 'output volume of (get volume settings)'").text
    self.run("osascript -e 'set volume output volume 1'; afplay /System/Library/Sounds/Ping.aiff")
    self.run(f"osascript -e 'set volume output volume {volume if volume.isdigit() else 50}'")
    time.sleep(2)
    log = subprocess.run(["/usr/bin/log", "show", "--start", self.since, "--info", "--debug", "--style", "compact",
                          "--predicate", 'process == "tccd"'], capture_output=True, timeout=120).stdout.decode(errors="replace")
    answers = decisions(log, self.helper)
    if ALLOWED in answers:
      raise Refused("macOS lets the VM use the microphone of this Mac, so the VM was stopped")
    if DENIED not in answers:
      raise Refused(f"macOS did not say that the VM has no microphone ({answers}), so the VM was stopped")


class Recording:
  """What the guest plays while the block runs. The sound is recorded inside the VM and never reaches the host."""

  def __init__(self, vm, name, seconds=120):
    self.vm, self.name, self.seconds = vm, name, seconds

  def __enter__(self):
    self.vm.run(f"cd {GUEST_DIR} && rm -f sound.wav sound.wav.started stop")
    self.process = self.vm.background(f"cd {GUEST_DIR} && ./hear record sound.wav stop {self.seconds}")
    self.vm.wait_for("the recording starts", lambda: self.vm.run(
      f"test -e {GUEST_DIR}/sound.wav.started", check=False).returncode == 0)
    return self

  def __exit__(self, *_):
    try:
      self.vm.run(f"touch {GUEST_DIR}/stop")
      output = self.process.communicate(timeout=30)[0].decode()
    finally:
      self.process.kill()
    if self.process.returncode:
      raise Failed("recording: " + output)
    folder = self.vm.output / "sound"
    folder.mkdir(exist_ok=True)
    (folder / f"{self.name}.wav").write_bytes(self.vm.run(f"cat {GUEST_DIR}/sound.wav").stdout)

  def expect(self, spoken, silent=()):
    """The sentences were spoken in this order, the others not at all. The same voice gives the pattern of each."""
    texts = [*spoken, *silent]
    quoted = " ".join("'" + text.replace("'", "'\\''") + "'" for text in texts)
    found = json.loads(self.vm.run(f"cd {GUEST_DIR} && ./hear compare sound.wav {quoted}", timeout=120).stdout)
    (self.vm.output / "sound" / f"{self.name}.json").write_text(json.dumps(found, ensure_ascii=False, indent=2) + "\n")
    heard, rest = found["matches"][:len(spoken)], found["matches"][len(spoken):]
    scores = ", ".join(f"{match['score']:.2f}" for match in heard)
    if any(match["score"] < 0.85 for match in heard):
      if found["lost"] > 0.3:
        raise Damaged(f"not proved: {found['lost']:.1f} s of the sound were lost, the Mac is too busy ({scores})")
      raise Failed(f"not every sentence was heard: {scores}")
    if any(match["score"] > 0.75 for match in rest):
      raise Failed("a sentence was heard that should not be read")
    for one, next_one in zip(heard, heard[1:]):
      # Each sentence has a stretch of its own, one after another.
      if next_one["second"] < one["second"] + one["length"] - 0.1:
        raise Failed(f"wrong order: {[match['second'] for match in heard]}")
    return f"heard in the sound ({scores}" + (f"; others at most {max(match['score'] for match in rest):.2f})" if rest else ")")


def heard(vm, name, act, spoken, silent=(), attempts=3):
  """Records the action until the recording is whole enough to judge. Only a damaged one is made again."""
  for attempt in range(1, attempts + 1):
    with Recording(vm, name if attempt == 1 else f"{name}-{attempt}") as recording:
      act()
    try:
      return recording.expect(spoken, silent) + (f", recording {attempt}" if attempt > 1 else "")
    except Damaged:
      if attempt == attempts:
        raise
      time.sleep(20)
