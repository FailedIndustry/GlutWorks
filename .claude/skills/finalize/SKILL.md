---
name: finalize
description: Run the GlutWorks finalization process on the current branch before a PR is considered done - sandboxed headless server checks, then a recorded playtest by GPT-6.1-Terra, with the report and media written into the PR body. Use when a feature or fix is ready, when asked to finalize, test, or playtest a branch, or before asking for review.
---

Follow the [PR handoff in AGENTS.md](../../../AGENTS.md#before-a-change-is-done) and
the [claims example](../../../harness/README.md#claims-and-the-packet). From the checkout
of the pushed PR head, run:

```
harness/gw finalize --pr <number>
```

- Write one observable claim per outcome. Each player-facing claim names its committed
  tour. The author’s short PR description is followed by the evidence that finalize adds.
- For each PR in a stack, give the reviewer its canonical URL, revision and seen/playable
  counts from the delivery receipt. Open the Packet tab there and check its claim controls.
- Open the PR as a draft (`gh pr create --draft`) and keep it one while you finalize. Mark it
  ready (`gh pr ready`) only once finalize has passed and nothing more is planned for it: an
  open PR that is not a draft may be merged at any time. Back to draft
  (`gh pr ready --undo`) before pushing further work to a ready PR.
- No PR yet: omit `--pr`; the report is written to `.gw/report.md`. Open the PR as a draft,
  then run `harness/gw publish --pr <number>` to post the same results.
- Quick loop while developing: `harness/gw lint` (a second), `harness/gw dump items <id>` (resolved definitions), `harness/gw headless --compare origin/main` (about 80 seconds).
- Exit status 0 means no new headless failures and a playtest verdict of pass. Read
  `.gw/report.md` either way and relay what it says, including a playtest that did not run.
- The playtest is there to show what happened, not to assign work. Do not start fixing its
  findings on your own and do not re-run it in a loop until it passes.
  - A `BLOCKER` means a thing the change is meant to do did not work. Confirm it yourself
    first; the playtester can be wrong. Then it is your call, or the call of whoever you
    are working for, whether to fix it now, open an issue, or accept it.
  - A `NOTE` is a suggestion, usually about visuals or wording, sometimes mistaken. Relay
    the ones worth knowing. Fix one only if it is clearly in scope and cheap; otherwise
    leave it or open an issue (`gh issue create`).
- A failure listed as "already failing on base" is not caused by the branch. Do not fix it
  in the same PR unless asked.
- When the change adds a mechanic the generic checks cannot see, add a check for it in the
  checks file for that plugin or feature (see `harness/README.md`, "Adding a check") in the
  same PR. Read the checks already in that file first; they are the ones the change is most
  likely to break.
- The playtest plays in a live session, which only T3 Code starts: call the
  `harness_session_start` tool and run finalize with the variables it
  returns. From a plain shell finalize reports the playtest as not run.
- `harness/gw doctor` explains anything missing. Never work around a missing game client or
  session by claiming the playtest passed; report it as not run.
