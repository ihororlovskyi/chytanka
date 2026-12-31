# Tests in a disposable macOS VM

`scripts/test-vm.py` installs the released Chytanka in a clean macOS, updates it to a candidate and uses both
like a person: through Finder, System Settings, the menu bar and the keyboard. The Mac you work on is not
touched: no window opens, no sound plays, the clipboard is not shared.

## Run

1. Once: install [Tart](https://tart.run) and make the template,
   `tart clone ghcr.io/cirruslabs/macos-sonoma-base:latest sonoma-base`. Leave it stopped.
2. Test a commit, a ZIP of `build-app.sh --archive` or a built app:

   ```sh
   scripts/test-vm.py --candidate HEAD
   ```

A cycle takes about 11 minutes. `build-app.sh --rc N` runs it by itself on a Mac that has the template, and ends
with an error unless everything passed. Without the template it builds the app, prints its path and ends with exit
code 3: built, not tested. The script starts nothing when less than 10 GiB of disk or too little memory is
free, when the template runs, or when two VMs already run. It sets `TART_NO_AUTO_PRUNE`, so Tart does not delete
downloaded images to make room. The version of the candidate must be higher than the released one.

Results are in `build/vm/<time>`: `report.md`, `report.json`, a screenshot after every check, and for a failed one
`FAILED-<check>` with the screen and the log of the app. Exit code 0 means that everything passed, 1 that
a check failed, 2 that nothing was started, 3 that nothing failed but some checks could not run: their names are
printed after `NOT TESTED`. `sound/` holds what the guest played while it read a selection.

The template is only cloned, and the report says whether its disk changed. The clone `chytanka-test-…` is deleted
at the end, also after an error or Control-C. After `kill -9` delete it yourself: `tart delete <name>`.

## Reading a selection

macOS asks for the password of an administrator before it allows Accessibility. The script never types a password
and never edits the permission database. A person allows it once, in a VM that is then only cloned:

```sh
scripts/test-vm.py identity
scripts/test-vm.py prepare --candidate HEAD
```

A window of the VM opens at the right switch. Type the password of the user of the VM (the image documents it, it is
not the one of your Mac) and choose Modify Settings. The VM is kept as `chytanka-ready`.

macOS ties the permission to the certificate, so each run signs a copy of the candidate with the one from
`identity`, installs it over the build in a clone and checks that the permission is still there, also after a
restart. The clean VM shows the other case: without the permission the app explains what is missing.

That a text was spoken is proved by sound: the guest records what it plays, `say` reads the same sentences with the
same voice, and the spectra are compared. A sentence that was read scores above 0.85, one that was not below 0.75.
On a busy Mac the guest loses pieces of the sound. They are left out of the comparison; when too little is left, the
sound is recorded again, up to three times, and then the check is `NOT TESTED`.

## The test certificate

1. It is `Chytanka VM Test Only`, self-signed, in a keychain of its own in
   `~/Library/Application Support/Chytanka VM Test`. The keychain is not in your search list.
2. It signs copies for these VMs and nothing else: no release, no candidate, no other app. The script takes only the
   bundle id of Chytanka and deletes the signed copy at the end of the run.
3. The private key cannot be exported from the keychain, and only `codesign` may use it. It never goes into a VM, Git
   or an `.env` file. The password of the keychain is a file beside it that only your account can read, so another
   program of your account could sign with it.
4. Therefore never allow Accessibility on a real Mac for an app signed with this certificate.
5. When the key is lost, expires (after 10 years) or may have leaked, delete that folder and the VM
   (`tart delete chytanka-ready`), then run `identity` and `prepare` again. Nothing else depends on it.

## What this does not test

1. The published build reads no selection here: its ad-hoc signature is new every time. The same commit does, signed
   for the test.
2. How the voice sounds on real speakers and headphones.
3. OpenAI and Gemini voices, translation: the VM gets no API keys. The local HolosTTS package is not copied either.
4. Real agents: summaries go through the adapter of the app, without Claude Code, Codex CLI or Pi.
5. SIP is off in the Cirrus Labs images. Gatekeeper is on, and the script checks that.
6. Other macOS versions, a physical keyboard, headphones, several displays, sleep.

Check 1-4 on a real Mac before a release.

## Another app

`tartvm.py` (clone, guest commands, restart, screenshots, report) and `ui.swift` (Accessibility and keys inside the
guest) and `hear.swift` (sound) know nothing about Chytanka. For another menu bar app copy them and write its own `test-vm.py`:

1. change the bundle id, the cask and the log lines that prove a result;
2. keep the order: install, signature, Gatekeeper, first open, permissions, functions, restart, update, uninstall;
3. find the names of the controls with `ui dump <bundle id>` in a clone;
4. start the app with `open`, never by its executable: a child of the guest agent borrows its permissions;
5. give it a test certificate of its own (`signing.py`) when it needs a permission;
6. call `Skipped` with a reason for everything the VM cannot show.
