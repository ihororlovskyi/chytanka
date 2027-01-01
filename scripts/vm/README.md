# VM tests of Chytanka

They install Chytanka in a disposable macOS VM, check it and delete the VM. Accessibility is given by a person, once, in a VM
that is kept for that: see [Permissions](#permissions). The Mac you work on is not touched: `run` and `functional` open no window on it, and its
clipboard, folders, Keychain and permissions are not shared with the VM.

Everything the tests need is in this repository.

## On a new Mac

1. An Apple Silicon Mac, Xcode, and [Tart](https://tart.run). Tart is found in `PATH`,
   `/Applications` and `~/Applications`, or through the variable `TART`.
2. The test account of the VM in the file `.env/.env`, which Git ignores. In the root of the main checkout:

   ```sh
   mkdir -p .env && (umask 077; printf 'TART_USERNAME=\nTART_USER_PASSWORD=\n' >> .env/.env)
   ```

   Then write the two values into the file with an editor. They belong to the account inside the VM, which the
   [documentation of the image](https://github.com/cirruslabs/macos-image-templates) names. Never use an account of your Mac.
3. From the root of the repository:

   ```sh
   scripts/vm-test.sh setup --download  # once: the image of macOS (about 30 GB) and the clean VM made from it
   scripts/vm-test.sh doctor            # what is ready, by names and without values; starts nothing
   ```

Nothing starts without the file. The tests read the name from it and compare it with the user of the guest. Of the password they
only check that it is there: nothing they do needs it, and they never type, print or copy it. It is for a person who works in
the window of `open` or `prepare`. The VM itself is described in [app.py](app.py).

## Every day

```sh
scripts/vm-test.sh run                      # life cycle of the released version
scripts/vm-test.sh run --candidate <path>   # the same with an .app or its ZIP as the update
scripts/vm-test.sh functional               # what the app does, for the last commit
scripts/vm-test.sh functional --candidate <commit, .app or ZIP>
scripts/vm-test.sh open --candidate <path>  # the same installation in a window, for a person
scripts/vm-test.sh prepare --candidate <path>  # once: a person allows this build in the window of a VM that is kept
scripts/vm-test.sh run --profile ready      # starts from that VM instead of the clean one
```

`open` leaves the VM running, with the question of macOS about Accessibility open in its window, and prints the command that
stops and deletes it. When macOS wants an approval of Launch at Login, the
report says where to give it. `prepare` keeps a stopped VM. Every other command deletes its VM, also after a failure or Control-C.

`--profile ready` tests an update, a restart and an uninstall sooner. When that VM was made from a candidate, Homebrew installed
nothing there, and the uninstall is skipped too. Its result is at best `INCOMPLETE`, because the installation
and the first open are not in it.

macOS allows two running VMs. When both places are taken the command names them and stops, or waits with `--wait MINUTES`. It
never stops a VM it did not start, and neither should you.

## Results

There are two verdicts, and one never stands for the other:

1. **Lifecycle** (`run`): installation, first start, Accessibility, update, restart of macOS, uninstall.
2. **Functional** (`functional`): what a user does with the app. The functions and the checks that prove them are in `app.py`.

| Verdict | Exit code | Meaning |
| --- | --- | --- |
| `PASS` | 0 | every check was made and passed |
| `FAIL` | 1 | a check failed, or there is no report to judge |
| `NOT RUN` | 2 | nothing was started |
| `INCOMPLETE` | 3 | nothing failed, but something was not tested. This is no pass |

`build/vm/<time>` holds `report.md` and `report.json` with every check, screenshots, and `lifecycle.json` or `functional.json`:
the same fields in both, `contract`, `app`, `kind`, `verdict`, `exit code`, `version`, `commit`, `functions` and `apart`.

`APART` in the output names what no VM can show: physical speakers and headphones, cloud and HolosTTS voices, real agents. Check that on a Mac.

## Permissions

macOS asks for an administrator before it allows Accessibility. This question is for a person. The runner types no password,
changes no rule of macOS and writes nothing into its list of permissions, also not in a VM that is deleted. In a clean VM
everything that needs the permission is `skipped`, the rest is tested, and both verdicts are `INCOMPLETE`.

For `functional` a person allows Accessibility once in a VM that is then only cloned:

```sh
scripts/test-vm.py identity
scripts/test-vm.py prepare --candidate HEAD
```

A window of the VM opens at the right switch. Type the password of the user of the VM (`TART_USER_PASSWORD`, never the one of
your Mac) and choose Modify Settings. The VM is kept as `chytanka-ready`. While it exists, `functional` signs a copy of the
candidate with the certificate of `identity` and installs it over the build in a clone, and macOS keeps the permission.

`scripts/test-vm.py --clean` leaves that VM and the certificate alone and tests everything but selections.

For `run --profile ready` the same is done with `scripts/vm-test.sh prepare --candidate <.app or ZIP>`, which keeps
`vmtest-chytanka-ready`. That permission holds for this very build and for builds signed with the same certificate.

The proof is the log line `accessibility trusted: true` of the app.

## Reading a selection

That a text was spoken is proved by sound: the guest records what it plays, `say` reads the same sentences with the
same voice, and the spectra are compared. A sentence that was read scores above 0.85, one that was not below 0.75.
On a busy Mac the guest loses pieces of the sound. They are left out of the comparison; when too little is left, the
sound is recorded again, up to three times, and then the check is `NOT TESTED`.

## Sound and the microphone

Tart has one switch for both directions: `--no-audio` takes the sound and the microphone away together.

1. `run` and `functional` keep it. The guest records its own sound, and nothing plays on your Mac.
2. `open` is for listening, so its VM has sound. It is started as an app of its own, never as a child of the terminal, which
   could lend it the microphone. Before you get the VM the runner makes the guest play a quiet sound and reads what macOS
   decided about the microphone. Unless macOS says that it refuses, the VM is stopped.

This was seen with Tart 2.43 on macOS 14.5: Tart has no entitlement for the microphone, so macOS refuses without asking. The
runner looks for that entitlement first and starts no VM with sound when a Tart has it.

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

1. How the voice sounds on real speakers and headphones.
2. OpenAI and Gemini voices, translation: the VM gets no API keys. The local HolosTTS package is not copied either.
3. Real agents: summaries go through the adapter of the app, without Claude Code, Codex CLI or Pi.
4. SIP is off in the Cirrus Labs images. Gatekeeper is on, and the script checks that.
5. Other macOS versions, a physical keyboard, headphones, several displays, sleep.

Check 1-3 on a real Mac before a release.

## Rules

1. Never put a real account, key or password into the VM or into a test, and never print or commit a value of `.env/.env`.
2. Never run the commands of these scripts that change the guest on a Mac.
3. The clean VM is only cloned. The tests refuse to start when it is running.
4. When macOS wants a person, do not get around it: the check is `skipped`, and the report names it.
5. What was skipped is not tested, whatever the reason is.

## CI

`python3 scripts/vm/test_vmtest.py` tests the runner itself, its verdicts, its reports and what it leaves behind. It needs no VM
and no `.env/.env`, runs in the CI of every pull request, and a failure makes the CI red. GitHub's runners cannot start a VM, so
`run` and `functional` are a stage of their own on an Apple Silicon Mac. A green CI is no proof of them.

Later that Mac can be a runner of its own. On a dedicated Apple Silicon Mac the same commands work
without a person: `doctor` ends with 2 while something is missing and with 0 when only both
places are `BUSY`, `--wait` queues, the exit codes are above, and `build/vm`
is the artifact to keep. The user of that Mac has to be logged in. Run one job at a time, and never one for a pull request of a
stranger: a build runs its code on that Mac before the VM starts.

## Files

1. `vmtest.py` is the command, `tartvm.py` the VM and the report, `ui.swift` looks at windows and presses keys inside the guest.
2. `functional.py` starts `scripts/test-vm.py` and judges its report. The contract of that script is at its top.
3. `app.py` is what is special about Chytanka, `auth.py` its permission, `sound.py` and `hear.swift` the sound of the guest, `signing.py` the test certificate.
4. `account.py` reads `.env/.env`.
5. After a change run `python3 scripts/vm/test_vmtest.py`, then `run` and `functional`.
