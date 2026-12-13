---
name: ocgo-worker
description: Hand work to the OCGO worker (a cheaper model via OpenCode Go, Muse Ember 1.1 by default) and review the result, in any project. Use when the user says "giao cho worker", "để worker làm", "chạy ocgo-worker", "hand this to the worker", when the master needs a code/test/commit task done by the worker, or when reviewing or re-assigning work the worker already did.
---

# OCGO worker: hand off, verify, review

Opus (the master) only uses its head: decides what "done" means, writes the brief, grades quality. The worker (a cheaper model, Muse Ember 1.1 by default) does the work, verifies itself and submits evidence. The master does not redo delegated work and **does not read long logs or whole code files**.

## Delegate or do it yourself (decide before writing a brief)

**Default: one agent does the whole job.** The worker is a cost trade (cheap model types the code), not a quality boost. Every delegation adds fixed costs: writing the brief, running verify, reviewing the diff, maybe a rework round. Delegate only when all four hold; if any one fails, **do it yourself**.

1. **Lots of mechanical work.** Expected code is ≥ ~3x the brief (bulk migration, tests for many modules, a rename or API change across many files, a port with a clear model). If the brief would paste most of the solution, or the job is under ~200 lines, do it yourself.
2. **A command measures "done".** A test, grep, CI run or `ocgo-check` the worker can run itself, and the master can re-run in one line. If "correct" depends on taste or eyes (motion, spacing, UI feel), do it yourself, or delegate only the skeleton and finish the feel yourself.
3. **Independent of the session.** A few files with clear paths are enough. If it needs a decision just made, a branch just merged, an open PR or a bug just seen in this session, do it yourself.
4. **A real reason to hand it off:** either several independent jobs can run **in parallel**, or the job should run **without the user watching** (long, or the user is away; cloud). Without one of these, doing it inline is faster and cheaper even when 1-3 hold.

Never delegate: debugging in progress, design or architecture decisions, anything ambiguous, one-file or small edits, and jobs where the brief is the hard part.

**Local or cloud follows where the master runs.** Master in the desktop app: local `--watch` (user approves commands). Master in a Claude Code cloud session: `--headless` in the background (see the cloud skill in the `ocgo` repo). Prefer local when the user wants to watch or the job needs uncommitted files or a dev server.

**Stop early on failure.** One rework round is the limit. If the second result is still wrong, `--verdict takeover` and finish it yourself; do not loop. Track record (`~/.local/state/ocgo/reviews.tsv`, 21 reviews Dec 2026): 18 pass first time on verifiable mechanical jobs (ports, data, tests, probes); the only takeover was a motion/animation job, and the root cause was the master's brief, not the worker.

Tell the user in one line before starting whether you chose "delegate" or "do it myself", and which condition decided it. Each `--watch` worker costs the user attention (trust, approving commands); when they are busy or away, do small jobs yourself.

## 0. Setup (once per project)

- If `.ocgo/` exists, read `config.sh` and `rules.md`. If there is a `CLAUDE.md`, read its master/worker section (project rules beat the rules here).
- Without `.ocgo/verify.sh`, `ocgo-verify` uses the auto-detecting template (`templates/verify-auto.sh`): `git diff --check`, shell syntax in the diff, Node test/lint/typecheck scripts, ruff/mypy/pytest, cargo test/clippy, go vet/test, swift test. It never builds Xcode/Gradle on its own.
- If more is needed, propose creating `.ocgo/verify.sh` (ask the user first): `verify-basic.sh` (a list of commands) or `verify-ui.sh` (dev server + Playwright screenshots of every state × viewport, checks console / horizontal scroll / clipped text / tap targets, builds `contact.png`; needs `npm i -D playwright`).
- Verify is the shared contract: the worker and the master run the same command. The worker cannot edit `.ocgo/` or the Checks section.

## 1. Brief (a file, then `--task-file`)

**The worker is a cheaper model (default Muse Ember 1.1; the 21 runs reviewed so far used DeepSeek V4.1 Flash, Haiku/Sonnet class). Such models are good when shown the way and prone to rambling or overdoing it when they have to guess; a weaker or different one may need an even smaller brief.** Opus decides all the design; the worker only executes. A brief for a cheap model must be:

- **Small:** one job touches about 1–3 files. Bigger jobs are split into several briefs in sequence.
- **Pointing at the exact spot:** full paths, names of the functions/components to change; paste the signature or the relevant snippet so the worker does not have to search.
- **Decided:** wherever there are several ways, Opus picks one and gives a short reason; the worker does not weigh architecture.
- **With a model to imitate:** point at a similar file/function in the repo ("do it like `src/x.ts`").
- **Numbered steps**, each with a quick way to self-check.
- **A NOT-to-do list:** no refactoring, no renaming, no new libraries, no edits outside the listed files, no extra "improvements", no format/style changes to other files.
- The Checks section always includes `ocgo-check no-diff-outside <allowed files>` to stop scope creep.

The worker cannot see the chat. Opus's most valuable contribution is deciding "done" before delegating.

```
# <task name>
## Goal
## Done when        (measurable, in words)
## References       (UI: image/Figma/example component, full paths; states needed: empty, loading, error, long data...)
## Context          (files to read; decisions already made; what must NOT change)
## Limits           (file scope, whether to push, whether tests may be edited)
## Checks           (code block, one command per line; exit 0 = pass. ocgo-verify runs it itself, the worker cannot edit it)
```

The `## Checks` section turns "Done when" into runnable commands, for any kind of work:

```
npm test -- src/cart.test.ts                    # code: the test for exactly what changed
grep -q 'export function parseSha' src/rules.ts # code: the API exists
ocgo-check ci-green android.yml                 # GitHub: CI is green on exactly the HEAD commit
ocgo-check pushed                               # branch pushed, matches HEAD
ocgo-check pr main                              # PR open into main, head matches HEAD
ocgo-check commits-conventional                 # commits follow the convention
ocgo-check no-diff-outside 'android/**' 'docs/**'  # nothing edited outside the scope
test "$(gh issue view 12 --json state -q .state)" = CLOSED   # issue
```

Write few commands, but on target: each command checks one thing that, if wrong, means the job is broken. Feedback for `--resume` may also have a `## Checks` section: its commands are added on top.

If a state is missing from `STATES` in verify-ui, write it in the brief so the worker adds a route/demo for it (the worker cannot edit `.ocgo/`; if `STATES` needs changing, the master asks the user and edits it).

One brief = one job = one branch.

### Splitting across several workers (Opus decides)

For heavy work Opus decides whether to split; it is not mandatory. Split when **all three** hold:
- the parts **do not touch the same files** (including config, lockfiles, shared index/export files);
- **no part needs another part's result** to start;
- each part has its own Checks and can be verified alone.

Do not split when: the parts edit the same file, the job is small (splitting costs more brief-writing and review than doing it once), or they share a single resource (a phone over adb, a local database, a measuring device).

Dependent parts run **in sequence**: the later part uses `--base worker/<earlier-part>` to start from the earlier part's branch.

How to run in parallel:
- At most about 3–4 workers at a time: the user must watch and approve commands in each watch tab.
- One watch terminal per worker (see "Where to run the watch terminal"), a different `--name` each; each worker gets its own worktree and branch.
- One Monitor waits for all of them: loop over the run directories and print whenever a run was allowed to stop by the Stop hook (the last line of `gate.log` is `allowed stop`) or has `DONE` (see section 3; do not use the `status:` line).
- Review each run as usual. When all pass, propose a merge order to the user (the worker may not merge). After the user merges, run `ocgo-verify --dir <repo>` on the merged branch to make sure the parts do not break each other.

## 2. Run

- **Always `--watch` (the default)**, never `--headless` unless the user says so explicitly. Exception: there is no TUI to watch in the cloud, so use `--headless` there.
- Run it in a watch terminal (next section), never through Bash:
  `ocgo-worker --name <name> [--branch feat/x] [--base main] --task-file <brief.md>`
- Base branch: `git fetch` right before running, then pass `--base origin/<branch>`. The local ref may be stale (for example after a PR merged on GitHub) and the worker would start from an old commit. Note: `--base origin/<branch>` makes the worker branch *track* the base branch, so a bare `git push` could push into the base branch (the deny rules only block main/master). The brief must state an explicit push command `git push -u origin HEAD:<worker-branch>` for the first push.
- New repo: the first time, Claude Code asks to trust the directory; remind the user to choose Yes (the master does not click for them).
- Default is flash. Move to a stronger model (`--list-models`, `--model`) only after flash has failed at this job.

### Where to run the watch terminal

`--watch` is a TUI, so it needs a terminal the user can see. Take the first that applies:

1. **Claude desktop app** (the `run_in_terminal` tool is available): run the command with `run_in_terminal`, then `show_pane` on that terminal tab.
2. **A terminal with panes** (rex, herdr, ghostty, tmux...), when `run_in_terminal` is not available and you are running inside one: open one new pane next to your own with that tool's CLI, for example `rex run --split=right -- bash -lc '<command>'` (check its `--help` for the exact flag), and read the output back with its capture command. One pane per worker.
3. **Neither:** open a new terminal window yourself and run the command there. On macOS: `osascript -e 'tell application "Terminal" to do script "<command>"'`. Tell the user which window it is.

Never run `--watch` through Bash: it has no TUI for the user to watch or approve commands in.

## 3. Wait

Do not poll with sleep. Monitor until the **Stop hook has allowed the worker to stop** (the last line of `gate.log` contains `allowed stop`) or the process has exited (`DONE`):
`until tail -n1 <run>/gate.log 2>/dev/null | grep -qE ' (allowed stop|cho dừng)' || test -f <run>/DONE; do sleep 3; done`

**Do not use the `status:` line in `result.md` as the done signal.** The worker often writes `status: done` *before* verifying; the Stop hook blocks it and the worker keeps going (fixing, `npm ci`, verifying again, sometimes downgrading to `partial`). Reviewing then means reviewing a half-finished version. In `--watch` the TUI stays open after it finishes, so `DONE` only appears when the user exits; do not wait for the PID to exit either.

Before reviewing, re-check: the last line of `gate.log` is `allowed stop`, and read `status:` *at that moment* (it may have changed). If it was blocked and the worker carried on, the new line in `gate.log` will be `blocked N/3`: keep waiting.

The worker cannot write `status: done` without a passing verify: the Stop hook blocks and makes it fix things, at most 3 times, then downgrades to `partial` itself.

## 4. Review in layers, cheap first

1. `ocgo-worker --review <run>` (Bash). One command, compact output:
   - the worker's self-reported status, number of rework rounds, number of hook blocks;
   - **verify re-run independently by the master** (project verify + Checks section); the full log is in a file, read it only on FAIL;
   - **claims vs reality**: the commit exists and is HEAD, the branch is right, the push matches origin, the CI run is for the right SHA and succeeded, the PR has the right branch and head;
   - **shortcuts / risks**: .skip/.only, disabled type/lint checks, `any`, empty catch, TODO, debug logging, key-like strings, deleted tests/asserts, code changed without tests, CI/check config touched, odd lockfile changes, binary files; with `file:line`.
   - A FAIL, or a WARN about tests/CI/shortcuts that the brief did not allow → rework straight away, no need to look further.
2. Diff: open only the exact `file:line` that step 1 points at, or the core file of the job (`git -C <worktree> diff <base> -- <file>`). Do not read a whole large diff. Logic that no test catches is for Opus to read itself, just that part.
3. UI: look at **one** image, `contact.png` (Read). Open single images or the browser pane only where in doubt; to try bad data use the `break-ui` skill.
4. Conclude and record:
   - **Pass**: `ocgo-worker --verdict <run> pass "short reason"`, tell the user the branch + evidence, propose merging (the user decides).
   - **Not pass**: `--verdict <run> rework "..."`, then hand it back on the same session: `ocgo-worker --resume <run> --task-file <feedback.md>` (run it in a watch terminal). The feedback names which image / file, what is wrong, what is expected.
   - **More than 2 rework rounds** or the work is mostly taste: `--verdict <run> takeover "..."`; the master does that part or rewrites the brief. Do not let the loop burn tokens.
   - Blocked / needs a decision: ask the user.

`~/.local/state/ocgo/reviews.tsv` collects every verdict: read it now and then to learn which kinds of work the worker does well and which to do yourself.

## 5. Clean up

After the user merges: `git -C <repo> worktree remove <worktree>`, delete the `worker/...` branch if unused. Ask before deleting.

## Hard rules (the script already blocks them; briefs still repeat them)

No push to main/master, no force-push, no tag/release, no merge, no changing remote/config, no editing `.ocgo/`. The key lives in `~/.config/ocgo/key`: never read, print or commit it.
