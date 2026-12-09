#!/usr/bin/env bash
# ocgo-worker — chạy một Claude Code "worker" (DeepSeek qua OpenCode Go) cho BẤT KỲ project nào.
# Master (Opus/Sonnet trong app) lập kế hoạch, giao việc, review. Worker sửa code, test, commit, báo cáo.
#
# Dùng:
#   ocgo-worker [--watch|--headless] [--model ID] [--name TÊN] [--project DIR] [--repo PATH]
#               [--branch NHÁNH] [--base REF] [--no-worktree] [--dry-run] ("việc" | --task-file FILE)
#   ocgo-worker --resume RUN ("nhận xét" | --task-file FILE)   giao lại trên đúng phiên worker cũ
#   ocgo-worker --runs                                           các lần chạy gần đây của project
#   ocgo-worker --review RUN                                     gói review gọn cho master (status, verify chạy lại, diff, cảnh báo, ảnh)
#   ocgo-worker --verdict RUN pass|rework|takeover "lý do"      ghi kết luận review (review.md + ~/.local/state/ocgo/reviews.tsv)
#   ocgo-worker --list-models
#
# Project: thư mục gần nhất có .ocgo/ (đi ngược lên từ --project hoặc thư mục hiện tại);
#   không có thì là gốc git của thư mục hiện tại, không nữa thì chính thư mục hiện tại.
# .ocgo/config.sh (tuỳ chọn, bash; dùng được $PROJECT): repo, model, workdir (repo|project),
#   worktree (1|0), runs_dir, extra_allowed, extra_denied.
# .ocgo/rules.md  (tuỳ chọn): luật riêng project, được ghép vào prompt của worker.
# Ưu tiên: tuỳ chọn dòng lệnh > biến môi trường OCGO_* > .ocgo/config.sh > mặc định.
#
# Worktree (mặc định bật khi có repo git): mỗi lần chạy một worktree riêng ở
#   ~/.local/state/ocgo/worktrees/<project>/<run>, nhánh worker/<tên> (hoặc --branch), tách từ --base (mặc định HEAD).
#   Nhờ vậy chạy song song được và không đụng thư mục bạn đang sửa. Gỡ sau khi merge: git worktree remove <đường dẫn>.
#
# Chế độ:
#   --watch    (mặc định) TUI. Lệnh trong allowlist tự chạy; sửa file trong thư mục làm việc tự chạy;
#              lệnh khác hỏi bạn duyệt; lệnh trong denylist bị chặn hẳn. Thoát bằng /exit.
#   --headless không TUI; lệnh ngoài allowlist bị từ chối.
#
# Mỗi lần chạy: <runs_dir>/<giờ>-<tên>/ gồm task.txt, meta.env, result.md, output.log (headless),
#   DONE (ghi khi tiến trình worker thoát). Mặc định runs_dir = ~/.local/state/ocgo/runs/<project>.
# Key: OCGO_KEY hoặc ~/.config/ocgo/key (chmod 600). Không in, không commit key.
set -euo pipefail

OCGO_HOME="${OCGO_HOME:-$HOME/.config/ocgo}"
STATE="${OCGO_STATE:-$HOME/.local/state/ocgo}"
BASE_URL="${OCGO_BASE_URL:-https://opencode.ai/inference/go/anthropic}"
KEY_FILE="$OCGO_HOME/key"
CALLER_PWD="$PWD"

# Tự chạy: đọc file, lệnh chỉ-đọc thông dụng, git thường, gh chỉ-đọc/chạy CI.
BASE_ALLOWED="Read,Grep,Glob,Bash(ls:*),Bash(cat:*),Bash(head:*),Bash(tail:*),Bash(grep:*),Bash(wc:*),Bash(date:*),Bash(mkdir:*),Bash(cp:*),Bash(shasum:*),Bash(sha256sum:*),Bash(git:*),Bash(gh run:*),Bash(gh workflow run:*),Bash(gh pr view:*),Bash(gh issue view:*),Bash(echo:*),Bash(cd:*),Bash(pwd),Bash(sort:*),Bash(uniq:*),Bash(tr:*),Bash(cut:*),Bash(diff:*),Bash(stat:*),Bash(file:*),Bash(strings:*),Bash(sleep:*),Bash(basename:*),Bash(dirname:*),Bash(realpath:*),Bash(ocgo-verify),Bash(ocgo-verify:*),Bash(ocgo-check:*),Bash(gh pr create:*),Bash(gh pr list:*),Bash(gh pr checks:*),Bash(gh issue list:*)"
# Chặn hẳn (khớp theo dòng lệnh; là lớp bảo vệ thêm, không thay việc đọc brief).
BASE_DENIED="Bash(git*push*main*),Bash(git*push*master*),Bash(git*push*--force*),Bash(git*push* -f*),Bash(git*push*--delete*),Bash(git*push*--tags*),Bash(git*push*+*),Bash(git tag*),Bash(git -C * tag*),Bash(git merge*),Bash(git -C * merge*),Bash(git*reset --hard*),Bash(git*clean*),Bash(git remote*),Bash(git -C * remote*),Bash(git config*),Bash(git -C * config*),Bash(git worktree remove*),Bash(gh pr merge*),Bash(gh release*),Bash(gh repo*),Bash(gh api*),Bash(gh auth*),Bash(rm -r*),Bash(sudo*),Edit(.ocgo/**),Write(.ocgo/**)"

die() { echo "ocgo-worker: $*" >&2; exit 1; }
clean_name() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '-'; }
# shellcheck disable=SC1091
. "$OCGO_HOME/lib.sh"
status_of() { ocgo_status "$1"; }

mode=watch; cli_model=""; name="worker"; cli_project=""; cli_repo=""; branch=""; base=""
no_wt=0; dry=0; list=0; runs=0; resume=""; task=""; review=""; verdict_run=""; verdict=""; run_path=""
while [ $# -gt 0 ]; do
  case "$1" in
    --watch) mode=watch ;;
    --headless) mode=headless ;;
    --model) cli_model="${2:?--model cần giá trị}"; shift ;;
    --name) name="$(clean_name "${2:?--name cần giá trị}")"; shift ;;
    --project) cli_project="${2:?--project cần giá trị}"; shift ;;
    --repo) cli_repo="${2:?--repo cần giá trị}"; shift ;;
    --branch) branch="${2:?--branch cần giá trị}"; shift ;;
    --base) base="${2:?--base cần giá trị}"; shift ;;
    --no-worktree) no_wt=1 ;;
    --dry-run) dry=1 ;;
    --resume) resume="${2:?--resume cần RUN}"; shift ;;
    --runs) runs=1 ;;
    --review) review="${2:?--review cần RUN}"; shift ;;
    --verdict) verdict_run="${2:?--verdict cần RUN}"; verdict="${3:?--verdict cần pass|rework|takeover}"; shift 2 ;;
    --run-path) run_path="${2:?}"; shift ;;
    --list-models) list=1 ;;
    --task-file) tf="${2:?--task-file cần giá trị}"; [ -r "$tf" ] || die "Không đọc được $tf"; task="$(cat "$tf")"; shift ;;
    -h|--help) sed -n '2,33p' "${BASH_SOURCE[0]}"; exit 0 ;;
    --) shift; task="$*"; break ;;
    -*) die "Tuỳ chọn không hợp lệ: $1 (xem --help)" ;;
    *) task="$1" ;;
  esac
  shift
done

# ---- Key ----
key="${OCGO_KEY:-}"
if [ -z "$key" ] && [ -r "$KEY_FILE" ]; then key="$(tr -d '[:space:]' < "$KEY_FILE")"; fi
if [ "$list" = 1 ]; then
  [ -n "$key" ] || die "Thiếu key Go (OCGO_KEY hoặc $KEY_FILE)."
  curl -fsS -H "Authorization: Bearer $key" "https://opencode.ai/zen/go/v1/models" || die "Không lấy được danh sách model."
  echo; exit 0
fi

# ---- Project ----
start="${cli_project:-$CALLER_PWD}"
start="$(cd "$start" 2>/dev/null && pwd -P)" || die "Không thấy thư mục project: $cli_project"
PROJECT=""; d="$start"
while :; do
  if [ -d "$d/.ocgo" ]; then PROJECT="$d"; break; fi
  [ "$d" = "/" ] && break
  d="$(dirname "$d")"
done
if [ -z "$PROJECT" ]; then PROJECT="$(git -C "$start" rev-parse --show-toplevel 2>/dev/null || echo "$start")"; fi
slug="$(clean_name "$(basename "$PROJECT")")"

# ---- Cấu hình: mặc định < .ocgo/config.sh < OCGO_* < dòng lệnh ----
repo=""; model="deepseek-v4.1-flash"; workdir="repo"; worktree=1; runs_dir=""; extra_allowed=""; extra_denied=""
# shellcheck disable=SC1091
if [ -f "$PROJECT/.ocgo/config.sh" ]; then . "$PROJECT/.ocgo/config.sh"; fi
repo="${OCGO_REPO:-$repo}"; model="${OCGO_MODEL:-$model}"
if [ -n "$cli_repo" ]; then repo="$cli_repo"; fi
if [ -n "$cli_model" ]; then model="$cli_model"; fi
if [ "$no_wt" = 1 ]; then worktree=0; fi
runs_dir="${runs_dir:-$STATE/runs/$slug}"
ALLOWED="${OCGO_ALLOWED:-$BASE_ALLOWED${extra_allowed:+,$extra_allowed}}"
DENIED="${OCGO_DENIED:-$BASE_DENIED${extra_denied:+,$extra_denied}}"

if [ -z "$repo" ]; then
  repo="$(git -C "$PROJECT" rev-parse --show-toplevel 2>/dev/null || true)"
else
  case "$repo" in /*) ;; *) repo="$PROJECT/$repo" ;; esac
  git -C "$repo" rev-parse --git-dir >/dev/null 2>&1 || die "Không phải repo git: $repo (dùng --repo hoặc repo= trong .ocgo/config.sh)"
  repo="$(git -C "$repo" rev-parse --show-toplevel)"
fi
if [ -z "$repo" ]; then worktree=0; workdir=project; fi

# ---- --runs ----
if [ "$runs" = 1 ]; then
  [ -d "$runs_dir" ] || { echo "Chưa có lần chạy nào ($runs_dir)."; exit 0; }
  echo "Project: $PROJECT   runs: $runs_dir"
  { ls -1t "$runs_dir" 2>/dev/null || true; } | head -15 | while IFS= read -r r; do
    st="$(status_of "$runs_dir/$r/result.md")"
    if [ ! -f "$runs_dir/$r/meta.env" ]; then ex="(bản cũ)"
    elif [ -f "$runs_dir/$r/DONE" ]; then ex="đã thoát ($(sed -n 's/^exit=//p' "$runs_dir/$r/DONE" 2>/dev/null || true))"; else ex="đang chạy / chưa thoát"; fi
    vd="$({ sed -n 's/^verdict: //p' "$runs_dir/$r/review.md" 2>/dev/null || true; } | tail -1)"
    printf '%-44s %-9s %-10s %s\n' "$r" "${st:--}" "${vd:--}" "$ex"
  done
  exit 0
fi

# Lấy các lệnh trong code block của mục "## Kiểm tra" (brief hoặc nhận xét).
extract_checks() { printf '%s\n' "$1" | awk '/^## /{sec=($0 ~ /^## Kiểm tra/); next} sec && /^```/{fence=!fence; next} sec && fence'; }
resolve_run() { case "$1" in /*) echo "$1" ;; *) echo "$runs_dir/$1" ;; esac; }
if [ -n "$run_path" ]; then resolve_run "$run_path"; exit 0; fi

# ---- --review: gói thông tin gọn cho master ----
if [ -n "$review" ]; then
  run_dir="$(resolve_run "$review")"
  [ -f "$run_dir/meta.env" ] || die "Không thấy lần chạy $run_dir (xem --runs)."
  # shellcheck disable=SC1091
  . "$run_dir/meta.env"
  code="${worktree_path:-$repo}"
  echo "== Run: $run_dir"
  echo "== Trạng thái (worker tự báo)"
  awk '/^## Trạng thái/{f=1;next} /^## /{f=0} f && NF' "$run_dir/result.md" 2>/dev/null || echo "(chưa có result.md)"
  rounds="$(grep -c '^=== Vòng ' "$run_dir/task.txt" 2>/dev/null || true)"; echo "vòng sửa: ${rounds:-0}"
  [ -f "$run_dir/gate.log" ] && echo "gate: $(grep -c 'chặn' "$run_dir/gate.log" || true) lần chặn"
  echo "== Verify (master chạy lại độc lập: verify của project + mục Kiểm tra của brief)"
  [ -n "${accept_file:-}" ] && [ -s "$accept_file" ] && echo "INFO kiểm tra riêng của việc: $(grep -cv '^#' "$accept_file" || true) lệnh ($accept_file)"
  "$OCGO_HOME/ocgo-verify.sh" --run "$run_dir" --as master || true
  if [ -n "$code" ] && git -C "$code" rev-parse --git-dir >/dev/null 2>&1; then
    b="${base_commit:-$(git -C "$code" merge-base HEAD main 2>/dev/null || git -C "$code" merge-base HEAD master 2>/dev/null || echo HEAD~1)}"
    echo "== Commit (${b:0:8}..HEAD)"
    git -C "$code" log --oneline "$b..HEAD" | head -10
    echo "== Diff stat"
    git -C "$code" diff --stat "$b" | tail -25
    "$OCGO_HOME/review-scan.sh" "$code" "$b" "$run_dir/result.md"
  fi
  echo "== Ảnh"
  for c in "$run_dir/evidence/contact.png" "$run_dir/evidence-master/contact.png"; do [ -f "$c" ] && echo "$c"; done
  echo "(xem ảnh contact trước; chỉ mở ảnh lẻ ở chỗ nghi ngờ)"
  exit 0
fi

# ---- --verdict: ghi kết luận review ----
if [ -n "$verdict_run" ]; then
  case "$verdict" in pass|rework|takeover) ;; *) die "verdict phải là pass, rework hoặc takeover." ;; esac
  run_dir="$(resolve_run "$verdict_run")"
  [ -f "$run_dir/meta.env" ] || die "Không thấy lần chạy $run_dir."
  # shellcheck disable=SC1091
  . "$run_dir/meta.env"
  rounds="$(grep -c '^=== Vòng ' "$run_dir/task.txt" 2>/dev/null || true)"
  reason="$(printf '%s' "$task" | tr '\t\n' '  ')"
  printf '\n## %s\nverdict: %s\nvòng sửa: %s\nmodel: %s\nlý do: %s\n' "$(date '+%Y-%m-%d %H:%M')" "$verdict" "${rounds:-0}" "$model" "$reason" >> "$run_dir/review.md"
  mkdir -p "$STATE"
  [ -f "$STATE/reviews.tsv" ] || printf 'time\tproject\trun\tmodel\trounds\tverdict\treason\n' > "$STATE/reviews.tsv"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(date '+%Y-%m-%d %H:%M')" "$slug" "$(basename "$run_dir")" "$model" "${rounds:-0}" "$verdict" "$reason" >> "$STATE/reviews.tsv"
  echo "Đã ghi: $run_dir/review.md và $STATE/reviews.tsv"
  exit 0
fi

[ -n "$task" ] || die "Thiếu mô tả việc (hoặc nhận xét khi --resume). Xem --help."
command -v claude >/dev/null || die "Không tìm thấy lệnh claude trong PATH."

export_env() {
  # Worker phải luôn đi qua OpenCode, không bao giờ dùng tài khoản Claude của người dùng.
  [ -n "$key" ] || die "Thiếu key Go: dừng để worker không rơi về tài khoản Claude."
  case "$BASE_URL" in https://opencode.ai/*) ;; *) die "BASE_URL không phải OpenCode: $BASE_URL" ;; esac
  export CLAUDE_CONFIG_DIR="$OCGO_HOME/claude-home"
  export ANTHROPIC_BASE_URL="$BASE_URL"
  export ANTHROPIC_AUTH_TOKEN="$key"
  unset ANTHROPIC_API_KEY CLAUDE_CODE_OAUTH_TOKEN CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_VERTEX
  export ANTHROPIC_SMALL_FAST_MODEL="$model"
  export ANTHROPIC_DEFAULT_SONNET_MODEL="$model" ANTHROPIC_DEFAULT_HAIKU_MODEL="$model" ANTHROPIC_DEFAULT_OPUS_MODEL="$model"
  export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1
  export OCGO_HOME OCGO_RUN_DIR="$run_dir" OCGO_PROJECT="$1" OCGO_CODE_DIR="$2" OCGO_ACCEPT="${accept_file:-}"
}

finish() {
  local rc="$1" st
  printf 'exit=%s\ntime=%s\n' "$rc" "$(date '+%Y-%m-%d %H:%M:%S')" > "$run_dir/DONE"
  st="$(status_of "$result")"
  osascript -e "display notification \"$name: ${st:-chưa có status}\" with title \"ocgo-worker xong\"" >/dev/null 2>&1 || true
  printf '\a' >&2
  echo ">> worker '$name' đã thoát (exit $rc, status: ${st:-chưa ghi}). Kết quả: $result" >&2
}

# Ghim acceptEdits và tắt auto mode. Hộp hỏi duyệt để sẵn lựa chọn "Yes, and switch to auto mode";
# bấm Enter là phiên chuyển sang auto, mà auto không chạy qua opencode.ai nên lệnh nào cũng bị hỏi.
# Mặc định bypassPermissions (không hỏi duyệt); denylist vẫn chặn cứng. Đổi lại bằng OCGO_PERMISSION_MODE=acceptEdits.
PERM_MODE="${OCGO_PERMISSION_MODE:-bypassPermissions}"
PIN_SETTINGS="{\"permissions\":{\"defaultMode\":\"$PERM_MODE\",\"disableAutoMode\":\"disable\"}}"

run_claude() {  # $1 = prompt, còn lại: cờ thêm (session)
  local prompt="$1"; shift
  local rc
  set +e
  if [ "$mode" = headless ]; then
    claude -p "$prompt" "$@" --model "$model" --permission-mode "$PERM_MODE" --settings "$PIN_SETTINGS" "${add_args[@]}" \
      --allowedTools "$ALLOWED" --disallowedTools "$DENIED" </dev/null 2>&1 | tee -a "$run_dir/output.log"
    rc=${PIPESTATUS[0]}
    [ -s "$result" ] || cp "$run_dir/output.log" "$result"
  else
    claude "$prompt" "$@" --model "$model" --permission-mode "$PERM_MODE" --settings "$PIN_SETTINGS" "${add_args[@]}" \
      --allowedTools "$ALLOWED" --disallowedTools "$DENIED"
    rc=$?
  fi
  set -e
  finish "$rc"
  return "$rc"
}

# ---- --resume: giao lại trên đúng phiên cũ ----
if [ -n "$resume" ]; then
  case "$resume" in /*) run_dir="$resume" ;; *) run_dir="$runs_dir/$resume" ;; esac
  [ -f "$run_dir/meta.env" ] || die "Không thấy lần chạy $run_dir (xem --runs)."
  # shellcheck disable=SC1091
  . "$run_dir/meta.env"
  if [ -n "$cli_model" ]; then model="$cli_model"; fi
  result="$run_dir/result.md"
  prev="$(grep -c '^=== Vòng ' "$run_dir/task.txt" 2>/dev/null || true)"
  round=$(( ${prev:-0} + 2 ))
  add_args=(); for a in "${meta_add_dirs[@]}"; do add_args+=(--add-dir "$a"); done
  prompt="=== Nhận xét của master (vòng $round) ===
$task

Sửa theo nhận xét trên, trong cùng thư mục và nhánh. Xong thì GHI ĐÈ $result theo đúng khung cũ, kể cả khối \"## Trạng thái\"."
  if [ "$dry" = 1 ]; then
    printf 'RESUME %s\n  session=%s  cwd=%s  model=%s  mode=%s\n--- prompt ---\n%s\n' "$run_dir" "$session_id" "$meta_cwd" "$model" "$mode" "$prompt"; exit 0
  fi
  [ -n "$key" ] || die "Thiếu key Go (OCGO_KEY hoặc $KEY_FILE)."
  printf '\n=== Vòng %s ===\n%s\n' "$round" "$task" >> "$run_dir/task.txt"
  rm -f "$run_dir/DONE" "$run_dir/.gate-count"
  newchecks="$(extract_checks "$task")"
  if [ -n "$newchecks" ]; then
    accept_file="${accept_file:-$STATE/accept/$(basename "$(dirname "$run_dir")")/$(basename "$run_dir").sh}"
    mkdir -p "$(dirname "$accept_file")"; [ -f "$accept_file" ] && chmod 644 "$accept_file"
    printf '# vòng %s\n%s\n' "$round" "$newchecks" >> "$accept_file"; chmod 444 "$accept_file"
    grep -q '^accept_file=' "$run_dir/meta.env" || printf 'accept_file=%q\n' "$accept_file" >> "$run_dir/meta.env"
  fi
  if [ "$round" -gt 3 ]; then echo "!! Vòng $round: đã sửa quá 2 vòng. Cân nhắc --model mạnh hơn, viết lại brief, hoặc master tự làm." >&2; fi
  export_env "$project" "${worktree_path:-${repo:-$project}}"; cd "$meta_cwd"
  echo ">> resume '$name' vòng $round | model=$model | mode=$mode | run=$run_dir" >&2
  run_claude "$prompt" --resume "$session_id"
  exit $?
fi

# ---- Lần chạy mới ----
stamp="$(date +%Y%m%d-%H%M%S)"; run_id="$stamp-$name"; run_dir="$runs_dir/$run_id"; result="$run_dir/result.md"
wt=""; existing=0
if [ "$worktree" = 1 ]; then
  if [ -n "$branch" ]; then
    if git -C "$repo" show-ref --verify --quiet "refs/heads/$branch"; then existing=1; fi
  else
    branch="worker/$name"
    if git -C "$repo" show-ref --verify --quiet "refs/heads/$branch"; then branch="worker/$name-$stamp"; fi
  fi
  wt="$STATE/worktrees/$slug/$run_id"
fi
code_dir="${wt:-$repo}"
if [ "$workdir" = project ] || [ -z "$code_dir" ]; then cwd="$PROJECT"; else cwd="$code_dir"; fi
add_dirs=("$run_dir")
if [ -n "$code_dir" ] && [ "$code_dir" != "$cwd" ]; then add_dirs+=("$code_dir"); fi
if [ "$PROJECT" != "$cwd" ] && [ "$PROJECT" != "$repo" ]; then add_dirs+=("$PROJECT"); fi
add_args=(); for a in "${add_dirs[@]}"; do add_args+=(--add-dir "$a"); done

rules=""
if [ -f "$PROJECT/.ocgo/rules.md" ]; then rules="
Luật riêng của project ($PROJECT/.ocgo/rules.md):
$(cat "$PROJECT/.ocgo/rules.md")"; fi
if [ -n "$wt" ]; then
  where="- Code: worktree riêng $wt, nhánh \`$branch\` (repo gốc $repo). Làm và commit trên nhánh này, không chuyển nhánh, không sửa repo gốc."
elif [ -n "$repo" ]; then
  where="- Code: repo $repo. Làm trên MỘT nhánh feature riêng cho việc này, không commit lên main/master."
else
  where="- Thư mục làm việc: $PROJECT (không có repo git)."
fi

prompt="$task

---
Quy ước worker:
- Bạn là worker: tự làm việc (sửa code, chạy test, commit) rồi báo cáo. Master chỉ review, nên báo cáo phải đủ để master tự kiểm lại.
- Chỉ làm đúng phạm vi brief, theo đúng thứ tự bước nếu có. Không refactor, không đổi tên, không thêm thư viện, không sửa file ngoài phạm vi, không 'cải thiện' thêm điều brief không yêu cầu. Brief đã chọn cách làm thì theo đúng cách đó. Thấy cần làm khác hay làm thêm: ghi vào mục 'Chưa chắc / còn lại' để master quyết, không tự làm.
$where
- Commit theo Conventional Commits: type(scope): summary.
- Chỉ push nhánh của bạn, và chỉ khi brief hoặc luật project yêu cầu; rà thông tin cá nhân, key, secret, file độc quyền trước khi push. Không merge, không tag/release, không force-push.
- Bị chặn quyền, hoặc việc cần phán đoán ngoài brief: dừng lại, ghi status: blocked và lý do. Không tìm cách khác để vượt.
- Không báo 'xong' khi chưa có bằng chứng.
- Tự verify trước khi báo xong: nếu project có .ocgo/verify.sh thì chạy \`ocgo-verify\` (chỉ in tóm tắt, log đầy đủ trong file), sửa đến khi PASS rồi dán dòng 'VERIFY: ...' vào mục Bằng chứng. Hook sẽ chặn status: done nếu chưa verify, verify fail, hoặc code đổi sau lần verify cuối. Thử khoảng 3 lần không qua thì ghi status: partial và lý do.
- Không sửa .ocgo/ và không sửa, xoá hay nới test có sẵn, trừ khi brief cho phép. Không dùng đường tắt để qua kiểm tra (.skip/.only, @ts-ignore, eslint-disable, catch rỗng, sửa workflow CI).
- Đổi logic thì viết hoặc cập nhật test cho thay đổi đó, trừ khi brief nói không cần.
- Mục \"## Kiểm tra\" của brief (nếu có) là lệnh master dùng để nghiệm thu; ocgo-verify tự chạy chúng. Việc GitHub kiểm bằng ocgo-check (ci-green, pushed, pr...): CI chưa xong thì chờ bằng gh run watch rồi verify lại.
- Khi kết thúc (kể cả khi dừng giữa chừng), ghi báo cáo vào $result đúng khung:
  # Kết quả: <tên việc>
  ## Đã làm
  ## Bằng chứng   (lệnh đã chạy + output chính, bảng test/benchmark nếu có)
  ## Chưa chắc / còn lại
  ## Trạng thái
  status: done | partial | blocked
  branch: <nhánh hoặc ->
  commit: <hash hoặc ->
  ci: <URL run CI hoặc ->
  pr: <số PR hoặc ->$rules"

if [ "$dry" = 1 ]; then
  cat <<EOF
project   = $PROJECT
config    = $( [ -f "$PROJECT/.ocgo/config.sh" ] && echo "$PROJECT/.ocgo/config.sh" || echo "(không có)" )
rules     = $( [ -f "$PROJECT/.ocgo/rules.md" ] && echo "$PROJECT/.ocgo/rules.md" || echo "(không có)" )
repo      = ${repo:-(không có)}
worktree  = ${wt:-(tắt)}
branch    = ${branch:--} $( [ "$existing" = 1 ] && echo "(đã có, sẽ checkout)" )
base      = ${base:-HEAD}
cwd       = $cwd
add-dirs  = ${add_dirs[*]}
run_dir   = $run_dir
model     = $model   mode = $mode
allowed   = $ALLOWED
denied    = $DENIED
--- prompt ---
$prompt
EOF
  exit 0
fi

[ -n "$key" ] || die "Thiếu key Go. Đặt OCGO_KEY hoặc ghi key vào $KEY_FILE (chmod 600)."
mkdir -p "$run_dir" "$OCGO_HOME/claude-home"
if [ -n "$wt" ]; then
  mkdir -p "$(dirname "$wt")"
  if [ "$existing" = 1 ]; then
    git -C "$repo" worktree add "$wt" "$branch" >&2 || die "Không tạo được worktree cho nhánh $branch (có thể đang được checkout ở chỗ khác)."
  else
    git -C "$repo" worktree add -b "$branch" "$wt" "${base:-HEAD}" >&2 || die "Không tạo được worktree $wt."
  fi
fi
base_commit=""
if [ -n "$repo" ]; then base_commit="$(git -C "$repo" rev-parse "${base:-HEAD}" 2>/dev/null || true)"; fi
printf '%s\n' "$task" > "$run_dir/task.txt"
accept_file="$STATE/accept/$slug/$run_id.sh"
checks="$(extract_checks "$task")"
if [ -n "$checks" ]; then mkdir -p "$(dirname "$accept_file")"; printf '%s\n' "$checks" > "$accept_file"; chmod 444 "$accept_file"; fi
session_id="$( { uuidgen 2>/dev/null || cat /proc/sys/kernel/random/uuid 2>/dev/null || python3 -c 'import uuid;print(uuid.uuid4())' 2>/dev/null; } | tr 'A-Z' 'a-z')"
[ -n "$session_id" ] || die "Không tạo được session id (cần uuidgen, /proc/sys/kernel/random/uuid hoặc python3)."
{
  printf 'name=%q\nsession_id=%q\nmodel=%q\nmode=%q\nmeta_cwd=%q\nproject=%q\nrepo=%q\nworktree_path=%q\nbranch=%q\n' \
    "$name" "$session_id" "$model" "$mode" "$cwd" "$PROJECT" "$repo" "$wt" "$branch"
  printf 'base_commit=%q\naccept_file=%q\n' "$base_commit" "$accept_file"
  printf 'meta_add_dirs=('; printf '%q ' "${add_dirs[@]}"; printf ')\n'
  printf 'ALLOWED=%q\nDENIED=%q\n' "$ALLOWED" "$DENIED"
} > "$run_dir/meta.env"

export_env "$PROJECT" "${code_dir:-$PROJECT}"; cd "$cwd"
echo ">> worker '$name' | model=$model | mode=$mode | project=$PROJECT" >&2
echo ">> code=${code_dir:-(không có)} ${branch:+| nhánh=$branch}" >&2
echo ">> run=$run_dir" >&2
run_claude "$prompt" --session-id "$session_id"
