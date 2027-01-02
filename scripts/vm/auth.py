"""The switches of Privacy & Security. Only a person moves them.

macOS asks for an administrator before it allows an app. The runner types no password, changes no rule of macOS and
writes nothing into its list of permissions. It can bring the question into the window of a VM and wait for the answer.
"""
import time

from tartvm import Failed, Skipped

SETTINGS = "com.apple.systempreferences"
REQUEST = "com.apple.accessibility.universalAccessAuthWarn"
PANES = {"Accessibility": "Privacy_Accessibility", "Input Monitoring": "Privacy_ListenEvent"}
ANSWER = 60 * 60
OTHER_BUILD = ("macOS shows no question: its switch is on for a build with another signature. `prepare` gives the place to this one, and "
               "the other loses it")


def needs_person(name, permissions):
  raise Skipped(f"{name} has no {' and no '.join(permissions)}. macOS wants an administrator to allow it, and only a person may "
                "answer: scripts/vm/README.md, Permissions")


def show_question(vm, name, permission):
  """Opens the question of macOS about one switch in the window of the VM. The app must have asked before."""
  if vm.element(REQUEST, "AXButton", "Open System Settings"):
    vm.press(REQUEST, "AXButton", "Open System Settings")
    time.sleep(1)
  vm.run("killall 'System Settings'", check=False)
  time.sleep(1.5)
  vm.run(f"open 'x-apple.systempreferences:com.apple.preference.security?{PANES[permission]}'")
  switch = name + "_Toggle"
  if vm.wait_element(SETTINGS, "AXCheckBox", switch, 30)["value"] == "1":
    return False
  time.sleep(1)
  vm.press(SETTINGS, "AXCheckBox", switch)
  time.sleep(3)
  if not vm.element(SETTINGS, "AXButton", "Modify Settings"):
    return False
  vm.screenshot("question-" + permission.lower().replace(" ", "-"))
  print(f"The window of the VM {vm.name} asks whether {name} may have {permission}. Type the password of the user of the VM "
        "there (TART_USER_PASSWORD of .env/.env, never the one of this Mac) and choose Modify Settings.", flush=True)
  return True


def ask_person(vm, name, permission):
  """The same, and waits for the answer. Whether the app has the permission then, only the app can say."""
  question = lambda: vm.element(SETTINGS, "AXButton", "Modify Settings")
  if show_question(vm, name, permission):
    print(f"Waiting {ANSWER // 60} minutes.", flush=True)
    try:
      # Twice, because a window that is just being drawn can be missing for a moment.
      vm.wait_for("the answer of a person", lambda: not question() and not time.sleep(2) and not question(), ANSWER)
    except Failed:
      raise Skipped(f"nobody answered whether {name} may have {permission}")
    time.sleep(2)
  if vm.element(SETTINGS, "AXButton", "Later"):
    vm.press(SETTINGS, "AXButton", "Later")
  vm.run("killall 'System Settings'", check=False)


def forget_privacy(vm, bundle):
  """Rows of an earlier build look the same and allow nothing."""
  if vm.run("sysctl -n kern.hv_vmm_present", check=False).text != "1":
    raise Failed("this is no virtual machine, nothing was changed")
  vm.run(f"tccutil reset All {bundle}")
