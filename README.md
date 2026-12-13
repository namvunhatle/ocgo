# ocgo

Run a Claude Code worker on any model available through OpenCode (via OpenCode Go) from any project. A master Claude session plans and reviews; the worker edits code, tests, commits and reports. The default model is Muse Ember 1.1 (`muse-ember-1.1-free`), but the model is a setting, not a limit.

## Install

```bash
./install.sh            # your own machine: master runs in the desktop app (local skill)
./install.sh --cloud    # Claude Code cloud session: master runs in the cloud (cloud skill)
```

An existing worker `settings.json` is kept on reinstall, so your own additions survive; add `--reset-settings` to rewrite it from the template (the old file is saved as `settings.json.bak-<time>`).

With no flag, a cloud session (`CLAUDE_CODE_REMOTE` set) gets the cloud skill and anything else the local one. Installs to `~/.config/ocgo` and `~/.local/bin` (make sure it is on `PATH`), links `ocgo-verify` and `ocgo-check`, writes the worker's `settings.json` (deny rules, `stop-gate` hook) and installs the `ocgo-worker` skill. Safe to re-run.

## Key

Set `OCGO_KEY` (for cloud, an environment variable or secret), or write it to `~/.config/ocgo/key` (`chmod 600`). Never commit it.

## Use

```bash
ocgo-worker "task or brief"             # local: --watch TUI, you approve commands
ocgo-worker --headless "task or brief"  # cloud / no TUI
ocgo-worker --list-models              # every model your OpenCode Go plan offers
ocgo-worker --model glm-5.3 "task"     # run this job on another model
ocgo-worker --help
```

Defaults: model `muse-ember-1.1-free`, endpoint `https://opencode.ai/inference/go/anthropic` (override with `OCGO_MODEL`, `OCGO_BASE_URL`). Per-project settings go in that project's `.ocgo/config.sh`.

## Choosing a model

Any model ID printed by `ocgo-worker --list-models` can be used. The worker passes the ID to the OpenCode Go endpoint as is. Precedence, highest first:

1. `--model ID` on the command line
2. `OCGO_MODEL` environment variable
3. `model=` in the project's `.ocgo/config.sh`
4. the default, `muse-ember-1.1-free`

### Thinking effort

The worker always runs at **`max` effort** unless told otherwise: `--effort LEVEL`, `OCGO_EFFORT`, or `effort=` in `.ocgo/config.sh` (same precedence as the model). Levels: `low`, `medium`, `high`, `xhigh`, `max`. It is passed to Claude Code as `--effort`. Lower it for cheap mechanical jobs if speed or token use matters.

Notes:

- Models differ in how well they follow a brief. A stronger model helps with a job that needs more judgment; a cheaper one suits mechanical jobs. See the skill for when to delegate at all.
- The 21 reviewed runs so far all used `deepseek-v4.1-flash` (18 passed). `muse-ember-1.1-free`, the default since this change, has only had a smoke test, so watch its first real jobs. Other models should work but are not tested here, and some may not support every tool-use feature Claude Code relies on. If one misbehaves, try another before changing the brief.
- The verification step (`ocgo-verify`) does not depend on the model, so the same checks apply whichever model does the work.

## Turning the worker off for a project

Put `enabled=0` in the project's `.ocgo/config.sh` (or set `OCGO_ENABLED=0`) to refuse new runs and `--resume`, so the master does the work itself. `--runs`, `--review`, `--verdict`, `--list-models` and `--dry-run` still work. `OCGO_ENABLED=1` overrides it for a single call.

## Following a headless run

A headless run (`--headless`, used in the cloud) writes one progress line per step to `output.log` and prints it as it goes: files read, commands run, errors, then the final answer. The raw events are kept in `events.jsonl`. To see what a run is doing without reading logs:

```bash
ocgo-worker --runs                  # find the run
ocgo-worker --tail <run>            # state (running / exited) and the last 30 progress lines
ocgo-worker --tail <run> --lines 80
```

It needs `python3`; without it the run falls back to plain text output as before. `--watch` runs have no log: you watch the terminal instead.

## Layout

| Path | Purpose |
| --- | --- |
| `ocgo-worker.sh` | the worker launcher |
| `ocgo-verify.sh`, `ocgo-check.sh`, `review-scan.sh` | verification and review helpers |
| `ocgo-progress.py` | turns a headless run's event stream into progress lines |
| `hooks/stop-gate.sh` | blocks `status: done` until verified |
| `templates/` | `verify.sh` starters |
| `skill/ocgo-worker-local/` | skill for a master running in the desktop app (`--watch`, you approve commands) |
| `skill/ocgo-worker/` | skill for a master running in a Claude Code cloud session (`--headless`) |

The review log (`~/.local/state/ocgo/reviews.tsv`) records the model used for each run, so you can compare models over time.

Result files use the headings `## Status`, `## Evidence`, `## Checks`.
