"""What the tests have to know about Chytanka: its names, its VM, and how it shows that macOS lets it work."""
from auth import OTHER_BUILD, ask_person, forget_privacy, needs_person, show_question
from sound import SoundVM
from tartvm import Failed, Skipped


class App:
  name, bundle, process, cask = "Chytanka", "com.ihororlovskyi.chytanka", "chytanka", "chytanka"
  # The clean VM and the image it is made from.
  template = "sonoma-base"
  image = "ghcr.io/cirruslabs/macos-sonoma-base@sha256:e2ebdfc4d354b336fe00d729c11a8136a019b8046f41cc183a2fe51b85d18f49"
  # The VM that `open` shows to a person: with sound, and without the microphone of the Mac.
  window_vm = SoundVM
  # Addresses that must lead nowhere in the VM. Without an API key the app calls only GitHub, for the update check.
  hosts = ()
  # What a user needs from the app, and the checks of scripts/test-vm.py that prove it. No check: not tested.
  functions = {
    "a selection is read aloud": ("selection-text", "selection-browser"),
    "the selection is copied and cleared": ("selection-copy",),
    "Control-Escape without a selection": ("selection-none",),
    "Escape and Stop during a selection": ("selection-keys",),
    "the shortcut without the permission": ("candidate-permission", "candidate-hot-key"),
    "voice and its sample": ("candidate-voice", "selection-voice"),
    "queue of agent summaries": ("candidate-queue", "selection-queue"),
    "pause and stop of a summary": ("candidate-pause", "candidate-stop-menu", "candidate-stop-key"),
    "reading speed": ("candidate-speed",),
    "Enabled switch": ("candidate-enabled",),
    "reading log without the text": ("candidate-log",),
    "Check for Updates": ("candidate-updates",),
    "reading after a restart": ("selection-restart",),
    "Fn-Control": (),
    "English words in Ukrainian letters": (),
  }
  # What no VM can show. A person checks it on a Mac, and no result here speaks about it.
  apart = ("sound of real speakers and headphones", "OpenAI and Gemini voices, translation", "HolosTTS voices",
           "summaries of real agents", "an installation on a Mac that never had the app")
  # Settings that the app writes by itself: another app of the VM may not count that as a change.
  own_settings = ()
  # Whether macOS has a question for a person only when a new build replaces one that was used.
  asks_after_update = False
  PERMISSIONS = ("Accessibility",)
  ALLOWED = "the app logs accessibility trusted: true"

  def __init__(self, vm):
    self.vm = vm
    self.path = f"/Applications/{self.name}.app"

  def running(self):
    return self.vm.run(f"pgrep -x '{self.process}'", check=False).returncode == 0

  def open(self):
    if not self.running():
      self.vm.run(f"open '{self.path}'")
    self.vm.wait_for("the menu bar icon", lambda: self.vm.element(self.bundle, "AXMenuBarItem", ""), 30)

  def quit(self):
    if self.running():
      # Not through Apple Events: macOS would ask whether the guest agent may send them.
      self.vm.run(f"pkill -x '{self.process}'", check=False)
      self.vm.wait_for("the app quits", lambda: not self.running())

  def menu(self, item):
    self.vm.press(self.bundle, "AXMenuBarItem", "")
    self.vm.press(self.bundle, "AXMenuItem", item)

  def trusted(self):
    self.quit()
    since = self.vm.run("sleep 1; date '+%Y-%m-%d %H:%M:%S'").text
    self.open()
    query = (f"/usr/bin/log show --start '{since}' --info --style compact "
             f"--predicate 'subsystem == \"{self.bundle}\"' | grep -o 'accessibility trusted: [a-z]*' | tail -1")
    return self.vm.wait_for("the app logs its permission", lambda: self.vm.run(query, check=False).text, 30).endswith("true")

  def authorize(self):
    """What the app logs about its permission. Nothing here gives it."""
    if not self.trusted():
      needs_person(self.name, self.PERMISSIONS)
    return self.ALLOWED

  def confirm(self):
    """The same where the permission was there before, so a missing one is a failure."""
    if not self.trusted():
      raise Failed("the app lost Accessibility")
    return self.ALLOWED

  def ask_person(self):
    if self.trusted():
      return self.ALLOWED
    # The row of an older signature would stand in the way of a person who allows this one.
    self.quit()
    forget_privacy(self.vm, self.bundle)
    self.open()
    ask_person(self.vm, self.name, "Accessibility")
    # Whoever chose Cancel has not allowed the app, and that is no fault of the app.
    return self.authorize()

  # An update with another signature has no permission. The one that was given stays for the builds it was given to.
  new_build = authorize

  def for_person(self):
    """In a window: the question of macOS stays open."""
    if not self.trusted():
      if not show_question(self.vm, self.name, "Accessibility"):
        raise Skipped(OTHER_BUILD)
      needs_person(self.name, self.PERMISSIONS)
    return self.ALLOWED

  def forget(self):
    """What the uninstall leaves and a new installation must not find. The settings are gone already."""
    self.vm.run("rm -rf ~/Library/Logs/Chytanka")

  def settings(self):
    self.open()
    if not self.vm.element(self.bundle, "AXCheckBox", "Launch at Login"):
      self.menu("Settings…")
    self.vm.wait_element(self.bundle, "AXCheckBox", "Launch at Login")

  def switch(self, name, on):
    """A checkbox of the Settings window."""
    self.settings()
    value = "1" if on else "0"
    if self.vm.wait_element(self.bundle, "AXCheckBox", name)["value"] != value:
      self.vm.press(self.bundle, "AXCheckBox", name)
    self.vm.wait_for(f"{name} is {value}", lambda: self.vm.element(self.bundle, "AXCheckBox", name)["value"] == value)

  def start_at_login(self):
    self.switch("Launch at Login", True)
