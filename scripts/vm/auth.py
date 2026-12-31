"""The switches of Privacy & Security, moved inside a disposable clone without any password.

Everything here runs in the guest through `sudo` and `security` of macOS, and only after the guest has shown that it
is a virtual machine. The clone is deleted afterwards; the template and the Mac of the user keep their rules.
"""
from contextlib import contextmanager
import subprocess
import time

from tartvm import Failed, GUEST_DIR, Skipped

SETTINGS = "com.apple.systempreferences"
REQUEST = "com.apple.accessibility.universalAccessAuthWarn"
PANES = {"Accessibility": "Privacy_Accessibility", "Input Monitoring": "Privacy_ListenEvent"}
# System Settings asks for all four at once when a switch of Privacy & Security moves. With three of them allowed
# macOS 14.8 still wants a password. To see them: log show --info --predicate 'process == "authd"' in the guest,
# the line "evaluates 4 rights".
RIGHTS = ("system.preferences", "system.preferences.security", "com.apple.DiskManagement.reserveKEK",
          "system.services.directory.configure")


def only_in_guest(vm):
  if vm.run("sysctl -n kern.hv_vmm_present", check=False).text != "1":
    raise Failed("this is no virtual machine, nothing was changed")


@contextmanager
def no_administrator(vm):
  """Inside the block System Settings of this clone asks for no administrator. Then its own rules are back."""
  only_in_guest(vm)
  folder = f"{GUEST_DIR}/rights"
  vm.run(f"mkdir -p {folder}")
  # Nothing changes before every rule is saved.
  for right in RIGHTS:
    vm.run(f"security authorizationdb read {right} > {folder}/{right} 2>/dev/null && test -s {folder}/{right}")
  try:
    for right in RIGHTS:
      vm.run(f"sudo -n security authorizationdb write {right} allow")
    yield
  finally:
    # One rule that does not come back must not keep the others from it.
    lost = []
    for right in RIGHTS:
      try:
        vm.run(f"sudo -n security authorizationdb write {right} < {folder}/{right}")
      except (Failed, subprocess.TimeoutExpired, OSError):
        lost.append(right)
    if lost:
      raise Failed("macOS did not take back its rules for " + ", ".join(lost))


def allow_privacy(vm, name, permission):
  """The switch of the app in Privacy & Security, moved as a user does it. The app must have asked before."""
  if vm.element(REQUEST, "AXButton", "Open System Settings"):
    vm.press(REQUEST, "AXButton", "Open System Settings")
    time.sleep(1)
  with no_administrator(vm):
    vm.run("killall 'System Settings'", check=False)
    time.sleep(1.5)
    vm.run(f"open 'x-apple.systempreferences:com.apple.preference.security?{PANES[permission]}'")
    switch = name + "_Toggle"
    if vm.wait_element(SETTINGS, "AXCheckBox", switch, 30)["value"] != "1":
      time.sleep(1)
      vm.press(SETTINGS, "AXCheckBox", switch)
      # The switch moves before macOS has decided, so only the app can say that it worked.
      time.sleep(3)
      if vm.element(SETTINGS, "AXButton", "Modify Settings"):
        vm.screenshot("password-" + permission.lower().replace(" ", "-"))
        vm.press(SETTINGS, "AXButton", "Cancel")
        raise Skipped("macOS still asks for a password here, and the runner never types one. Use `open` and allow it by hand")
      if vm.element(SETTINGS, "AXButton", "Later"):
        vm.press(SETTINGS, "AXButton", "Later")
    vm.run("killall 'System Settings'", check=False)


def forget_privacy(vm, bundle):
  """Rows of an earlier build look the same and allow nothing."""
  only_in_guest(vm)
  vm.run(f"tccutil reset All {bundle}")
