# ocgo

Run a Claude Code worker on DeepSeek (via OpenCode Go) from any project. A master Claude session plans and reviews; the worker edits code, tests, commits and reports.

## Install

```bash
./install.sh
```

Installs to `~/.config/ocgo` and `~/.local/bin` (make sure it is on `PATH`), links `ocgo-verify` and `ocgo-check`, writes the worker's `settings.json` (deny rules, `stop-gate` hook) and installs the `ocgo-worker` skill. Safe to re-run.

## Key

Set `OCGO_KEY` (for cloud, an environment variable or secret), or write it to `~/.config/ocgo/key` (`chmod 600`). Never commit it.

## Use

```bash
ocgo-worker "task or brief"             # local: --watch TUI, you approve commands
ocgo-worker --headless "task or brief"  # cloud / no TUI
ocgo-worker --list-models
ocgo-worker --help
```

Defaults: model `deepseek-v4.1-flash`, endpoint `https://opencode.ai/inference/go/anthropic` (override with `OCGO_MODEL`, `OCGO_BASE_URL`). Per-project settings go in that project's `.ocgo/config.sh`. To switch the worker off for a project, set `enabled=0` there (or `OCGO_ENABLED=0`): new runs and `--resume` are refused with a message telling the master to do the task itself, while `--runs`, `--review` and `--verdict` keep working. `OCGO_ENABLED=1` overrides it for one call.

## Layout

| Path | Purpose |
| --- | --- |
| `ocgo-worker.sh` | the worker launcher |
| `ocgo-verify.sh`, `ocgo-check.sh`, `review-scan.sh` | verification and review helpers |
| `hooks/stop-gate.sh` | blocks `status: done` until verified |
| `templates/` | `verify.sh` starters |
| `skill/ocgo-worker/` | Claude Code skill for the master session |

Result files use the headings `## Status`, `## Evidence`, `## Checks`.
