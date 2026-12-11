# Reviewing Pull Requests

A checklist for reviewing PRs on this tree. It exists because the mistakes it
prevents are the ones that actually happened: a PR accepted after it had
already been merged, a report of ten shellcheck issues that did not exist, a
diff read against the wrong base, and raptor-only code accepted into the common
overlay.

The theme is that content review is the easy half. **State and context are the
checks that get skipped, and they are the cheap ones.**

## Before reading any code

Run these first. Each has caught a real error.

```bash
gh pr view N --json state,baseRefName,headRefOid,mergeable,mergeStateStatus
```

- **`state`** — `MERGED` and `CLOSED` PRs still report their old
  `latestReviews` and `reviewDecision`. Reading those and assuming "open" has
  already produced a summary that listed merged PRs as pending. Always check
  `state` explicitly.
- **`baseRefName`** — most PRs target `master`, but `ciao` and `aperto` exist
  and carry different files. A PR against `ciao` must be reviewed against
  `ciao`.
- **`headRefOid`** — compare against what you reviewed last. A moving head
  means the review is stale; one PR here grew from 117 to 240 lines between
  reviews and the approval no longer applied.

Then diff against **its own base**, never master by habit:

```bash
git fetch -q origin pull/N/head
P=$(git rev-parse FETCH_HEAD)
git diff --stat $(git merge-base origin/<base> $P)..$P
```

A PR branched from an older master will show unrelated reverts in a
master-based diff — a qemu pin going backwards, an SDK pin changing. Those are
the branch being stale, not the author reverting things, and the distinction
only appears when the diff uses the merge base.

## While reading

- **Respect each file's real shebang.** `shellcheck -s sh` on a `#!/bin/bash`
  file invents violations: `local` and `echo -e` become errors. Ten phantom
  findings were reported twice this way. Let shellcheck read the shebang.
- **Check where new files live.** This tree distinguishes:
  - `overlay/` — applied to **every** build
  - `package/<pkg>/files/` — installed only when that package is selected
  - `scripts/` — host tooling, not shipped

  Raptor-only, prudynt-only or otherwise streamer-specific code must not land
  in `overlay/`. A script whose only purpose is `/etc/raptor.conf` belongs in
  `package/thingino-raptor/files/`, installed by that package. Check the
  location of every added file, not just whether the code is correct.
- **Never trust "nothing uses this" without the grep.** Run it.
- **A test passing on one branch proves nothing about another.** When a PR is
  duplicated across branches, check whether the files differ between them
  first: `git diff origin/master origin/ciao -- <file>`. One pair here differed
  by 53/47 lines, so the green test on one side was irrelevant to the other.
- **Package additions are inert until selected.** Confirm this rather than
  assume: a `bool` with no `default y`, nothing in `configs/` selecting it, and
  install steps guarded by `ifeq`. Only then does "contained in the package"
  hold.

## Before merging

- **Test-merge into a scratch worktree.** GitHub's `MERGEABLE` is computed, not
  proof. A clean textual merge can still be semantically wrong where two PRs
  add lines to the same `INSTALL_TARGET_CMDS` block.

  ```bash
  git worktree add --detach /tmp/mt origin/<base>
  cd /tmp/mt && git merge --no-commit --no-ff $P
  ```

  Then check the *result*, not just the absence of conflicts: both install
  lines present, both changes coexisting in a shared file, the file still
  parses.
- **Run the gate the PR touches.** If it changes CI, run the changed check
  against the whole tree. If it changes a script with tests, run them from the
  merged tree, not the PR branch.
- **Re-verify after the merge** with the tree at the new commit. It takes one
  command and closes the loop.

## What a review here cannot promise

Reviewing in this tree is static: shell tests, `git apply --check`, byte-diffs,
`node --check`, Prettier, shellcheck. A firmware build is 30+ minutes and
hardware validation is not available to the reviewer.

So a review can guarantee **state and context** — is this current, does it
target the right branch, do the files belong where they are, do the claimed
tests actually run. It cannot guarantee the change boots. Say which one you
are giving when approving, especially for anything touching `sysupgrade`, the
streamers, the kernel or shutdown sequencing.

## Reporting findings

- Give the number you measured, not the number you remember. "6 issues" and
  "14 issues" were both written for the same file in one session.
- When a tool disagrees with your expectation, suspect the invocation before
  the code.
- If a finding turns out to be your own error, correct it on the PR. Two
  reviews here carried a false claim about shellcheck; leaving them would have
  cost the author time chasing nothing.
