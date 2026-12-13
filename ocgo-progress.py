#!/usr/bin/env python3
"""ocgo-progress: turn `claude -p --output-format stream-json --verbose` into readable progress lines.

Reads JSON events on stdin, prints one short line per step to stdout (flushed, so `tail -f` works)
and, with --events FILE, keeps the raw events there. Lines that are not JSON pass through unchanged.
Unknown event types are ignored, so a Claude Code update cannot break the run.
"""
import json
import sys
import time


def one_line(s, n=160):
    s = " ".join(str(s).split())
    return s if len(s) <= n else s[: n - 1] + "…"


def tool_summary(name, inp):
    inp = inp if isinstance(inp, dict) else {}
    if name == "Bash":
        return one_line(inp.get("command", ""), 140)
    for key in ("file_path", "path", "pattern", "url", "description"):
        if inp.get(key):
            return one_line(inp[key], 140)
    return ""


def emit(msg):
    print(time.strftime("%H:%M:%S") + " " + msg, flush=True)


def main():
    events = None
    if "--events" in sys.argv:
        events = open(sys.argv[sys.argv.index("--events") + 1], "a", encoding="utf-8")
    for raw in sys.stdin:
        line = raw.rstrip("\n")
        if not line.strip():
            continue
        try:
            ev = json.loads(line)
        except ValueError:
            print(line, flush=True)
            continue
        if events:
            events.write(line + "\n")
            events.flush()
        if not isinstance(ev, dict):
            continue
        t = ev.get("type")
        if t == "system" and ev.get("subtype") == "init":
            emit("start  model=%s" % ev.get("model", "?"))
        elif t == "assistant":
            content = (ev.get("message") or {}).get("content") or []
            for part in content if isinstance(content, list) else []:
                if not isinstance(part, dict):
                    continue
                if part.get("type") == "text" and part.get("text", "").strip():
                    emit("says   " + one_line(part["text"]))
                elif part.get("type") == "tool_use":
                    emit("%-6s %s" % (part.get("name", "tool")[:6], tool_summary(part.get("name"), part.get("input"))))
        elif t == "user":
            content = (ev.get("message") or {}).get("content") or []
            for part in content if isinstance(content, list) else []:
                if isinstance(part, dict) and part.get("type") == "tool_result" and part.get("is_error"):
                    body = part.get("content")
                    if isinstance(body, list):
                        body = " ".join(str(b.get("text", "")) for b in body if isinstance(b, dict))
                    emit("error  " + one_line(body or "tool error", 140))
        elif t == "result":
            emit("done   turns=%s time=%ss%s" % (
                ev.get("num_turns", "?"),
                round((ev.get("duration_ms") or 0) / 1000),
                " ERROR" if ev.get("is_error") else "",
            ))
            text = ev.get("result")
            if isinstance(text, str) and text.strip():
                print("\n" + text.strip(), flush=True)


if __name__ == "__main__":
    try:
        main()
    except BrokenPipeError:
        pass
