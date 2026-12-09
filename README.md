# ocgo

Worker OCGO: giao việc cho DeepSeek (qua OpenCode Go) từ Claude Code.

## Cài

```bash
./install.sh
```

## Key

Đặt biến môi trường `OCGO_KEY` (secret của cloud environment) hoặc ghi vào `~/.config/ocgo/key` (chmod 600). Không commit key.

## Chạy

- Local: `ocgo-worker ...` (mặc định `--watch`, TUI để duyệt lệnh).
- Cloud (không có TUI): `~/.config/ocgo/ocgo-worker.sh --headless ...`

Cấu hình riêng mỗi project nằm trong `.ocgo/config.sh` của project đó. Skill: `skill/ocgo-worker/SKILL.md`.
