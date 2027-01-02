# AGENTS.md

Chytanka is a macOS menu bar app that reads the selected text aloud in Ukrainian. It is a Swift package:
the app is in `Sources/chytanka`, the logic without a user interface in `Sources/ChytankaCore`.

## Work and checks

1. Before a commit run what CI runs: `python3 scripts/vm/test_vmtest.py`, `python3 scripts/vm/test_shared.py`, `swift test` and
   `plutil -lint Resources/Info.plist Resources/uk.lproj/Localizable.strings`.
1. To try a change, run `scripts/build-app.sh` and ask the user to quit the installed Chytanka before
   you open `build/Chytanka.app`: two running copies both answer Control-Escape. Both share one
   Accessibility grant, so do not reset it with `tccutil` unless the user asks.
1. A release candidate passes `scripts/test-vm.py` before it is installed or released: `scripts/build-app.sh --rc N`
   runs it in the VM `apps-shared`. Exit code 0 is the only pass; name the checks after `NOT TESTED` in the report. It is no
   verdict about a release: name `Lifecycle` and `Functional` of `scripts/vm-test.sh` too, with the functions that have
   no check. The rules for the test certificate are in `scripts/vm/README.md`.
1. `README.md` and `README.uk.md` say the same in two languages: change both.
1. The version is in `package.json` and twice in `Resources/Info.plist`: change all three together.
1. Test the app in the macOS VM `apps-shared`, on your own and from this repository alone:
   1. `scripts/vm-test.sh doctor` says what is missing. It checks that `.env/.env` exists, that Git ignores it and
      that `TART_USERNAME` and `TART_USER_PASSWORD` are set, without showing a value. `scripts/vm/README.md` says
      how to make the file on a new Mac. When both are set, never ask the user for them again.
   1. `scripts/vm-test.sh run --candidate <.app or ZIP>` tests the life cycle (install, Accessibility, update, restart, uninstall),
      `scripts/vm-test.sh functional` what the app does.
   1. `Lifecycle PASS` and `Functional PASS` are two results, and `INCOMPLETE` is no pass: name what was not
      tested. `open` keeps the VM in a window for a person,
   with sound and without the microphone of the Mac.
   1. macOS asks for an administrator before it allows Accessibility. Only a person answers, once, in the window that
      `prepare` opens (`scripts/vm/README.md`, Permissions). Never type the password into it, never change the rules of
      macOS for it, also not in a VM: without the answer the result is `INCOMPLETE`.
   1. When macOS wants a person, do not get around it: report that one blocker. Never use an account or a password
      of the Mac itself, never print a value of `.env/.env` and never commit the file.
   1. Other apps live in that VM too. A job removes the earlier version of this app, tests the new one and leaves it there:
      change nothing else in the VM, never delete it and make no copy of it for a test.
   1. One job and one VM at a time: wait with `--wait MINUTES`, and never stop or change a VM you did not start.
1. The runner has tests of its own, which need no VM and run in CI: `python3 scripts/vm/test_vmtest.py` and
   `python3 scripts/vm/test_shared.py`. A new function of the app needs its check in `scripts/test-vm.py` and its line in
   `scripts/vm/app.py`.

## Git and replies

1. The signs §1-§9 are permanent identifiers of the rules, not their order in this document. §4 covers
   only the local checkout and branch: the limits on commits, pushes and tags hold after a squash too.
1. §2 In replies to the user, give every mention of an issue, pull request or merge request as a
   Markdown link to it (`[#247](https://github.com/<owner>/<repo>/pull/247)`, from another
   repository `[<owner>/<repo>#66](...)`), in lists and tables too: the Claude Code terminal
   makes a link clickable, and a bare number is not.
1. §3 One task, one worktree: make a new branch only together with its worktree from the fresh
   `origin/main` (`git fetch origin`, then
   `git worktree add --no-track -b <branch> <path> refs/remotes/origin/main`). The main checkout (the
   first path of `git worktree list`) always stays on the fresh `main`: make no branch and do no task
   in it. Update it (`git merge --ff-only refs/remotes/origin/main`) only when it has no uncommitted
   changes. Do not switch a worktree to `main`: a branch checked out in a worktree blocks
   `git switch main` in the main checkout.
1. §4 After a squash merge bring the main checkout to the fresh `main` (`git fetch origin`, on another
   branch also `git switch main`, then `git merge --ff-only refs/remotes/origin/main`), remove the
   worktree of the merged branch (`git worktree remove <path>`; it deletes the ignored files in it
   without a message: first copy to the main checkout those whose content no command can bring back (a
   filled `.env/` file, say), overwrite nothing there, and when a file there differs or a copy fails,
   keep the worktree and report it) and delete the merged local branch with `git branch -D <branch>`: Git
   does not see a squashed branch as merged, so `git branch -d` may refuse it. Leave a main checkout with
   uncommitted changes, or on the branch of another open PR, as it is and report it. Remove the worktree
   and the branch only when both checks hold: `git rev-parse --verify refs/heads/<branch>` prints the
   merged head of the PR (`gh pr view <n> --json headRefOid`), and merging the branch into `origin/main`
   would change nothing: `git merge-tree --write-tree refs/remotes/origin/main refs/heads/<branch>`
   succeeds and prints the same tree as `git rev-parse --verify "refs/remotes/origin/main^{tree}"`. On an
   error or a difference keep both and tell the user which check failed.
1. §6 Name a new branch `YYMMDDtHHMM-dev-session` by the current local date and time (a lowercase `t`,
   `date +%y%m%dt%H%M`), without a topic or a version number.
1. §7 Uncommitted changes you did not make (the user's or another session's) are valid: work on top of
   them, do not revert them, and do not include them in your commits unless asked.
1. §8 The user's personal preferences are in the gitignored `AGENTS.local.md` beside this file: when it
   exists, read it before the first reply. In a worktree without it, read the one in the main checkout
   (the first path of `git worktree list`). Where the two files disagree, this one wins.
   @AGENTS.local.md
1. §9 Before a commit, merge or PR open the skill `git-gotchas`; before a shell script or a scripted text
   edit, `shell-gotchas`; before running a subagent or an agent CLI, and before writing a brief for one,
   `agent-cli-gotchas`; before editing a workflow, `actions-gotchas`. When the one you need is not
   installed, name it in one line of the final reply and go on without it.
