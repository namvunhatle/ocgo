#!/usr/bin/env bash
# ocgo-check — các phép kiểm dựng sẵn để master viết vào mục "## Kiểm tra" của brief.
# Mỗi phép in một dòng PASS/FAIL và exit 0/1. Chạy trong thư mục code (worktree).
#
#   ocgo-check ci-green [WORKFLOW]        mọi run CI của commit HEAD (hoặc chỉ WORKFLOW, vd android.yml) đã xong và success.
#                                         Chưa xong thì FAIL kèm lệnh `gh run watch` để chờ, không tự chờ.
#   ocgo-check pushed                     nhánh hiện tại đã push và origin trùng HEAD.
#   ocgo-check pr [BASE]                  có PR mở từ nhánh hiện tại (vào BASE nếu có), head của PR trùng HEAD.
#   ocgo-check clean                      không còn thay đổi chưa commit.
#   ocgo-check commits-conventional [BASE] mọi commit từ BASE (mặc định main) đúng Conventional Commits.
#   ocgo-check no-diff-outside GLOB...    diff so với main chỉ đụng các đường dẫn khớp GLOB (vd 'android/**').
set -uo pipefail
cmd="${1:-}"; shift || true
head="$(git rev-parse HEAD 2>/dev/null)" || { echo "FAIL ocgo-check: không phải repo git"; exit 1; }
branch="$(git branch --show-current)"
ok() { echo "PASS $*"; exit 0; }
no() { echo "FAIL $*"; exit 1; }
base_ref() { local b="${1:-}"; [ -n "$b" ] && { echo "$b"; return; }; git rev-parse --verify -q origin/main >/dev/null && echo origin/main || echo main; }

case "$cmd" in
  ci-green)
    wf="${1:-}"
    args=(run list --commit "$head" --json databaseId,name,workflowName,status,conclusion,url --limit 50)
    [ -n "$wf" ] && args+=(--workflow "$wf")
    out="$(gh "${args[@]}" -q '.[] | [.databaseId, .workflowName, .status, (.conclusion // "-"), .url] | @tsv' 2>&1)" || no "ci-green: gh lỗi: ${out:0:150}"
    [ -n "$out" ] && [ "${out:0:1}" != "[" ] || no "ci-green: không có run CI nào cho ${head:0:8}${wf:+ ($wf)}. Đã push và chạy 'gh workflow run $wf --ref $branch' chưa?"
    bad=0; pend=0
    while IFS=$'\t' read -r id name st concl url; do
      if [ "$st" != completed ]; then pend=1; echo "     đang chạy: $name ($st) → chờ: gh run watch $id"
      elif [ "$concl" != success ]; then bad=1; echo "     $name: $concl $url"; fi
    done <<< "$out"
    [ "$bad" = 0 ] || no "ci-green: có run CI không success cho ${head:0:8}"
    [ "$pend" = 0 ] || no "ci-green: CI cho ${head:0:8} chưa xong"
    ok "ci-green: mọi run CI của ${head:0:8}${wf:+ ($wf)} success"
    ;;
  pushed)
    [ -n "$branch" ] || no "pushed: đang ở detached HEAD"
    remote="$(git ls-remote origin "refs/heads/$branch" 2>/dev/null | cut -f1)"
    [ -n "$remote" ] || no "pushed: nhánh $branch chưa có trên origin"
    [ "$remote" = "$head" ] || no "pushed: origin/$branch = ${remote:0:8}, HEAD = ${head:0:8}"
    ok "pushed: origin/$branch trùng HEAD ${head:0:8}"
    ;;
  pr)
    want="${1:-}"
    info="$(gh pr view "$branch" --json number,state,baseRefName,headRefOid,url -q '[.number,.state,.baseRefName,.headRefOid,.url]|@tsv' 2>&1)" || no "pr: không có PR cho nhánh $branch"
    IFS=$'\t' read -r num state baseb hoid url <<< "$info"
    [ "$state" = OPEN ] || no "pr: PR #$num đang $state"
    [ -z "$want" ] || [ "$baseb" = "$want" ] || no "pr: PR #$num vào $baseb, cần $want"
    [ "$hoid" = "$head" ] || no "pr: head của PR #$num là ${hoid:0:8}, HEAD là ${head:0:8} (chưa push?)"
    ok "pr: #$num OPEN vào $baseb, trùng HEAD ($url)"
    ;;
  clean)
    n="$(git status --porcelain | wc -l | tr -d ' ')"
    [ "$n" = 0 ] || no "clean: còn $n file chưa commit"
    ok "clean: không còn thay đổi chưa commit"
    ;;
  commits-conventional)
    b="$(base_ref "${1:-}")"
    badc="$(git log --format=%s "$b..HEAD" | grep -Ev '^(feat|fix|docs|style|refactor|perf|test|build|ci|chore|revert)(\([^)]+\))?!?: .+' || true)"
    [ -z "$badc" ] || no "commits-conventional: commit sai quy ước: $(printf '%s' "$badc" | head -3 | tr '\n' ';')"
    ok "commits-conventional: mọi commit từ $b đúng quy ước"
    ;;
  no-diff-outside)
    [ $# -gt 0 ] || no "no-diff-outside: cần ít nhất một GLOB"
    b="$(base_ref "")"; outside=""
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      hit=0; for g in "$@"; do
        # shellcheck disable=SC2053
        if [[ "$f" == $g ]]; then hit=1; break; fi
      done
      [ "$hit" = 1 ] || outside+="$f "
    done < <(git diff --name-only "$b...HEAD")
    [ -z "$outside" ] || no "no-diff-outside: đụng file ngoài phạm vi: ${outside:0:200}"
    ok "no-diff-outside: diff chỉ trong $*"
    ;;
  ""|-h|--help) sed -n '2,13p' "${BASH_SOURCE[0]}"; exit 0 ;;
  *) no "ocgo-check: không biết phép kiểm '$cmd' (xem --help)" ;;
esac
