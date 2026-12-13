---
name: ocgo-worker
description: Hand work to the OCGO worker (a cheaper model via OpenCode Go, Muse Ember 1.1 by default) from a Claude Code cloud session and review the result. Use when the user says "giao cho worker", "để worker làm", "chạy ocgo-worker", "hand this to the worker", when the master needs a code/test/commit task done by the worker, or when reviewing or re-assigning work the worker already did.
---

# OCGO worker (cloud): hand off, verify, review

The **master** is this session (Opus or Sonnet). It decides what "done" means, writes the brief, grades quality. The **worker** (a cheaper model, Muse Ember 1.1 by default) edits code, verifies itself and reports with evidence. The master does not redo delegated work and **does not read long logs or whole code files**.

## 0. Cloud setup (once per session)

The container is ephemeral and has no TUI.
- `OCGO_KEY` is an environment secret. Never read, print or commit it.
- `ocgo-worker` must be on PATH. If `command -v ocgo-worker` fails, run `./install.sh --cloud` from the ocgo repo (idempotent). Needs `claude`, `git`, `gh`.
- If the project has `.ocgo/`, read `config.sh` and `rules.md`; read `CLAUDE.md` too (project rules beat these).
- Without `.ocgo/verify.sh`, `ocgo-verify` auto-detects: `git diff --check`, shell syntax in the diff, Node test/lint/typecheck, ruff/mypy/pytest, cargo, go, swift. It never builds Xcode/Gradle. For more, propose `.ocgo/verify.sh` from `templates/verify-basic.sh` (command list) or `verify-ui.sh` (Playwright screenshots, `contact.png`); ask the user first. The worker cannot edit `.ocgo/` or the Checks section.
- **Work lives only in the container.** The worker must push its branch (`git push -u origin HEAD:<worker-branch>`, stated in the brief) or the work is lost when the container is reclaimed.
- `gh pr ...` may be refused in cloud (GraphQL). Then use `gh api repos/{owner}/{repo}/pulls` for PRs, and keep `ocgo-check pr` out of Checks.

## 1. Delegate or do it yourself

**Default: one agent does the whole job.** The worker is a cost trade (a cheap model types the code), not a quality boost. Every delegation adds fixed costs: the brief, verify, diff review, maybe a rework round. Delegate only when all four hold; if any one fails, **do it yourself**.

1. **Lots of mechanical work.** Expected code ≥ ~3x the brief (bulk migration, tests for many modules, a rename or API change across many files, a port with a clear model). If the brief would paste most of the solution, or the job is under ~200 lines, do it yourself.
2. **A command measures "done"** (test, grep, CI, `ocgo-check`) that the worker runs itself and you can re-run in one line. If "correct" depends on taste or eyes (motion, spacing, UI feel), do it yourself, or delegate only the skeleton.
3. **Independent of this session.** A few files with clear paths are enough. If it needs a decision just made, an open PR or a bug just seen, do it yourself.
4. **A real reason to hand it off:** several independent jobs can run **in parallel**, or the job should run **without the user watching** (long, or the user is away). Without one, doing it inline is faster and cheaper.

Never delegate: debugging in progress, design or architecture decisions, anything ambiguous, small edits, or jobs where the brief is the hard part.

**One rework round is the limit.** If the second result is still wrong, `--verdict takeover` and finish it yourself; do not loop.

Tell the user in one line before starting: "delegate" or "do it myself", and which condition decided it.

## 2. Brief (a file, then `--task-file`)

The worker is a cheaper model (default Muse Ember 1.1; the 21 runs reviewed so far used DeepSeek V4.1 Flash, Haiku/Sonnet class). Such models are good when shown the way and prone to overdoing it when they have to guess; a weaker or different one may need an even smaller brief. The master decides all design. A brief must be:

- **Small:** one job = about 1–3 files = one branch. Bigger jobs are split into briefs in sequence.
- **Pointing at the exact spot:** full paths, function/component names, the relevant signature or snippet.
- **Decided:** where there are several ways, pick one; the worker does not weigh architecture.
- **With a model to imitate:** "do it like `src/x.ts`".
- **Numbered steps**, each with a quick self-check.
- **A NOT-to-do list:** no refactoring, renaming, new libraries, edits outside the listed files, extra "improvements", or style changes elsewhere.
- Checks always include `ocgo-check no-diff-outside <allowed files>`.

The worker cannot see the chat. Deciding "done" before delegating is the master's most valuable contribution.

```
# <task name>
## Goal
## Done when        (measurable, in words)
## References       (example files/components, full paths; states needed: empty, loading, error, long data...)
## Context          (files to read; decisions already made; what must NOT change)
## Limits           (file scope, push command, whether tests may be edited)
## Checks           (code block, one command per line; exit 0 = pass. ocgo-verify runs it, the worker cannot edit it)
```

`## Checks` turns "Done when" into runnable commands:

```
npm test -- src/cart.test.ts                       # the test for exactly what changed
grep -q 'export function parseSha' src/rules.ts    # the API exists
ocgo-check ci-green android.yml                    # CI green on exactly the HEAD commit
ocgo-check pushed                                  # branch pushed, matches HEAD
ocgo-check pr main                                 # PR open into main, head matches HEAD
ocgo-check commits-conventional                    # commits follow the convention
ocgo-check no-diff-outside 'android/**' 'docs/**'  # nothing edited outside the scope
```

Few commands, each on target. Feedback for `--resume` may also have `## Checks`; its commands are added on top.

### Splitting across several workers

Split only when **all three** hold: parts touch **different files** (including config, lockfiles, shared index files); **no part needs another's result**; each has its own Checks. Otherwise do not split. Dependent parts run in sequence with `--base worker/<earlier-part>`. Run at most 3–4 in parallel, a different `--name` each (own worktree and branch).

## 3. Run

Always `--headless`, started with Bash `run_in_background: true`:

```bash
git fetch origin
ocgo-worker --headless --name <name> [--branch feat/x] --base origin/<branch> --task-file <brief.md>
```

- Fetch first and pass `--base origin/<branch>`: a local ref may be stale. That makes the worker branch *track* the base, so a bare `git push` could hit the base branch (deny rules only block main/master): the brief must give the explicit `git push -u origin HEAD:<worker-branch>`.
- Default model is flash. Move to a stronger one (`--list-models`, `--model`) only after flash failed at this job.
- Parallel workers: one background Bash per worker.

## 4. Wait

Do not poll or sleep. The background command ends when the worker process exits; you are notified. Then `<run>/DONE` exists (find the run with `ocgo-worker --runs`).

To tell the user what the worker is doing while it runs (it cannot be watched in the cloud), use `ocgo-worker --tail <run>`: it prints `state: running|exited` and the last 30 progress lines (`--lines N` for more), one line per step the worker took (files read, commands run, errors, the final answer). Call it when the user asks, or once after a long wait; do not loop on it. The raw events are in `<run>/events.jsonl` if a step needs a closer look.

**Do not trust the `status:` line in `result.md` before the process exits.** The worker may write `status: done` before verifying; the Stop hook blocks it (max 3 times, then downgrades to `partial`). `gate.log` shows `blocked N/3` or `allowed stop`. Read `status:` only after the exit.

## 5. Review in layers, cheap first

1. `ocgo-worker --review <run>`: one compact output:
   - self-reported status, rework rounds, hook blocks;
   - **verify re-run independently by the master** (project verify + Checks); the full log is in a file, read it only on FAIL;
   - **claims vs reality**: commit exists and is HEAD, branch right, push matches origin, CI run is for the right SHA, PR has the right head;
   - **shortcuts/risks** with `file:line`: .skip/.only, disabled type/lint, `any`, empty catch, TODO, debug logging, key-like strings, deleted tests, code without tests, CI/check config touched, odd lockfile changes, binaries.
   - A FAIL, or a WARN the brief did not allow → rework immediately.
2. Diff: open only the `file:line` from step 1 or the core file (`git -C <worktree> diff <base> -- <file>`). Logic no test catches is for the master to read, just that part.
3. UI work: Read `contact.png` (one image). Open single images only where in doubt.
4. Record the verdict:
   - **Pass**: `ocgo-worker --verdict <run> pass "reason"`; tell the user branch + evidence and propose a PR/merge (the user decides; the worker may not merge).
   - **Rework**: `--verdict <run> rework "..."`, then `ocgo-worker --resume <run> --headless --task-file <feedback.md>` (background Bash). Feedback names the file/image, what is wrong, what is expected.
   - **More than 2 rework rounds**, or mostly taste: `--verdict <run> takeover "..."`; the master does that part or rewrites the brief.
   - Blocked / needs a decision: ask the user.

After parallel workers all pass, propose a merge order, then run `ocgo-verify --dir <repo>` on the merged result.

`~/.local/state/ocgo/reviews.tsv` collects verdicts: it shows which jobs the worker does well.

## 6. Clean up

After the user merges: `git -C <repo> worktree remove <worktree>` and delete the `worker/...` branch if unused. Ask before deleting.

## Hard rules (the script already blocks them; briefs repeat them)

No push to main/master, no force-push, no tag/release, no merge, no changing remote/config, no editing `.ocgo/`. Never read, print or commit the key.
