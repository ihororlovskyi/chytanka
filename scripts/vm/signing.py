"""A signing identity for test builds that run only inside a VM.

macOS keeps a permission for builds signed with one certificate. This one exists so that a test never needs the
certificate of the candidates or a click on Allow. Its private key lives in a keychain of its own on this Mac,
cannot be exported from it and is open to codesign alone. The keychain is not in the search list of the user.
"""
import os
from pathlib import Path
import plistlib
import re
import secrets
import subprocess
import tempfile

NAME = "Chytanka VM Test Only"
HOME = Path.home() / "Library/Application Support/Chytanka VM Test"
KEYCHAIN = HOME / "signing.keychain-db"
PASSWORD = HOME / "keychain-password"
CERTIFICATE = HOME / "certificate.pem"


class SigningError(Exception):
  pass


def environment():
  # codesign looks only in the search list, and with a home of its own this keychain is the only one in it.
  return {"HOME": str(HOME), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "TMPDIR": tempfile.gettempdir()}


def security(*commands):
  """Commands go through the standard input: arguments of a process are visible to everyone."""
  result = subprocess.run(["/usr/bin/security", "-i"], input="".join(line + "\n" for line in commands).encode(),
                          env=environment(), capture_output=True)
  text = (result.stdout + result.stderr).decode(errors="replace")
  if result.returncode or "error" in text.lower() or "SecKeychain" in text:
    # The output of security can repeat its command, and the command holds the password.
    raise SigningError(f"security {commands[0].split()[0]} failed with exit {result.returncode}")
  return text


def exists():
  return KEYCHAIN.exists()


def fingerprint():
  text = subprocess.check_output(["/usr/bin/openssl", "x509", "-in", str(CERTIFICATE), "-noout", "-fingerprint", "-sha1"])
  return text.decode().split("=")[1].strip().replace(":", "").lower()


def create():
  """Makes the identity once. Never replaces one: a new certificate would lose the permission in the VM."""
  if HOME.exists():
    raise SigningError(f"{HOME} exists already")
  old = os.umask(0o077)
  try:
    (HOME / "Library/Preferences").mkdir(parents=True)
    password, transfer = secrets.token_hex(24), secrets.token_hex(24)
    PASSWORD.write_text(password)
    with tempfile.TemporaryDirectory(prefix="chytanka-key.") as folder:
      work = Path(folder)
      (work / "config").write_text(f"""[req]
distinguished_name = name
x509_extensions = signing
prompt = no
[name]
CN = {NAME}
[signing]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
""")
      (work / "transfer").write_text(transfer)
      run = lambda *command: subprocess.run(["/usr/bin/openssl", *command], check=True, capture_output=True, cwd=work)
      run("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-sha256", "-days", "3650", "-config", "config",
          "-keyout", "key.pem", "-out", str(CERTIFICATE))
      run("pkcs12", "-export", "-inkey", "key.pem", "-in", str(CERTIFICATE), "-name", NAME,
          "-out", "identity.p12", "-passout", "file:transfer")
      security(f'create-keychain -p {password} "{KEYCHAIN}"',
               f'set-keychain-settings -lut 600 "{KEYCHAIN}"',
               f'unlock-keychain -p {password} "{KEYCHAIN}"',
               # -x: the key can never be exported again. -T: only codesign may use it.
               f'import "{work}/identity.p12" -k "{KEYCHAIN}" -f pkcs12 -P {transfer} -x -T /usr/bin/codesign',
               f'set-key-partition-list -S apple: -s -k {password} "{KEYCHAIN}"',
               f'list-keychains -d user -s "{KEYCHAIN}"',
               f'lock-keychain "{KEYCHAIN}"')
  finally:
    os.umask(old)
  return fingerprint()


def sign(app, bundle):
  """Signs a test copy of one app. The keychain is open only while codesign works."""
  if not exists():
    raise SigningError("no test identity, make it with: scripts/test-vm.py identity")
  info = plistlib.loads((Path(app) / "Contents/Info.plist").read_bytes())
  if info["CFBundleIdentifier"] != bundle:
    raise SigningError(f"this identity signs only {bundle}")
  security(f'unlock-keychain -p {PASSWORD.read_text()} "{KEYCHAIN}"')
  try:
    result = subprocess.run(["/usr/bin/codesign", "--force", "--sign", fingerprint().upper(), str(app)],
                            env=environment(), capture_output=True, timeout=60)
  finally:
    security(f'lock-keychain "{KEYCHAIN}"')
  if result.returncode:
    raise SigningError("codesign: " + result.stderr.decode())
  details = subprocess.run(["/usr/bin/codesign", "-dr", "-", str(app)], capture_output=True)
  requirement = re.search(r"designated => (.*)", (details.stdout + details.stderr).decode()).group(1)
  if fingerprint() not in requirement.lower():
    raise SigningError("the signature does not name the test certificate: " + requirement)
  return requirement
