#!/usr/bin/env bash
# review-scan — phần máy móc của review, để Opus chỉ đọc kết luận ngắn.
# Dùng: review-scan.sh <thư mục code> <base commit> <result.md>
# In hai mục: đối chiếu lời khai trong result.md với git/GitHub, và các đường tắt/rủi ro trong diff.
# Dòng bắt đầu bằng PASS / WARN / FAIL; tối đa 3 ví dụ mỗi loại, kèm file:dòng để Opus mở đúng chỗ.
set -uo pipefail
code="$1"; b="$2"; res="$3"
g() { git -C "$code" "$@"; }
field() { { sed -n "s/^$1:[[:space:]]*//p" "$res" 2>/dev/null || true; } | tail -1 | tr -d '`' | awk '{print $1}'; }

echo "== Đối chiếu lời khai"
head="$(g rev-parse HEAD)"; cur_branch="$(g branch --show-current)"
c="$(field commit)"; br="$(field branch)"; ci="$(field ci)"; pr="$(field pr)"
if [ -z "$c" ] || [ "$c" = "-" ]; then echo "WARN không khai commit"
elif ! g cat-file -e "$c^{commit}" 2>/dev/null; then echo "FAIL commit $c không tồn tại"
elif ! g merge-base --is-ancestor "$c" HEAD; then echo "FAIL commit $c không nằm trên nhánh hiện tại"
elif [ "$(g rev-parse "$c")" != "$head" ]; then echo "WARN commit khai $c không phải HEAD (${head:0:8}): có commit sau đó"
else echo "PASS commit $c = HEAD"; fi
if [ -n "$br" ] && [ "$br" != "-" ] && [ "$br" != "$cur_branch" ]; then echo "FAIL khai nhánh $br, thực tế đang ở $cur_branch"; fi
has_origin=0; g remote get-url origin >/dev/null 2>&1 && has_origin=1
if [ "$has_origin" = 1 ] && [ -n "$cur_branch" ]; then
  remote="$(g ls-remote origin "refs/heads/$cur_branch" 2>/dev/null | cut -f1)"
  if [ -z "$remote" ]; then echo "INFO nhánh $cur_branch chưa push"
  elif [ "$remote" = "$head" ]; then echo "PASS origin/$cur_branch trùng HEAD"
  else echo "WARN origin/$cur_branch = ${remote:0:8}, HEAD = ${head:0:8}"; fi
fi
if [ -n "$ci" ] && [ "$ci" != "-" ]; then
  id="$(printf '%s' "$ci" | sed -n 's|.*/actions/runs/\([0-9]*\).*|\1|p')"
  if [ -z "$id" ]; then echo "WARN link CI không nhận ra: $ci"
  else
    info="$(cd "$code" && gh run view "$id" --json headSha,status,conclusion,workflowName -q '[.headSha,.status,(.conclusion // "-"),.workflowName]|@tsv' 2>/dev/null)"
    if [ -z "$info" ]; then echo "WARN không đọc được run CI $id"
    else
      IFS=$'\t' read -r sha st concl wf <<< "$info"
      if [ "$sha" != "$head" ]; then echo "FAIL run CI $id ($wf) chạy trên ${sha:0:8}, không phải HEAD ${head:0:8}"
      elif [ "$st" != completed ]; then echo "WARN run CI $id ($wf) chưa xong: $st"
      elif [ "$concl" != success ]; then echo "FAIL run CI $id ($wf): $concl"
      else echo "PASS run CI $id ($wf) success trên HEAD"; fi
    fi
  fi
fi
if [ -n "$pr" ] && [ "$pr" != "-" ]; then
  n="${pr#\#}"
  info="$(cd "$code" && gh pr view "$n" --json state,headRefName,headRefOid -q '[.state,.headRefName,.headRefOid]|@tsv' 2>/dev/null)"
  if [ -z "$info" ]; then echo "FAIL không thấy PR #$n"
  else
    IFS=$'\t' read -r st hb hoid <<< "$info"
    if [ "$hb" != "$cur_branch" ]; then echo "FAIL PR #$n từ nhánh $hb, không phải $cur_branch"
    elif [ "$hoid" != "$head" ]; then echo "WARN PR #$n head ${hoid:0:8} khác HEAD ${head:0:8}"
    else echo "PASS PR #$n ($st) trùng HEAD"; fi
  fi
fi
dirty="$(g status --porcelain | wc -l | tr -d ' ')"
[ "$dirty" = 0 ] || echo "WARN $dirty file chưa commit"

echo "== Đường tắt / rủi ro trong diff"
found=0
# Dòng thêm mới: in "file:dòng: nội dung" cho từng mẫu.
added="$(g diff -U0 "$b" | awk '
  /^\+\+\+ /{f=substr($0,7); next}
  /^@@/{split($3,a,","); n=substr(a[1],2)+0; next}
  /^\+/{print f ":" n ": " substr($0,2); n++}')"
scan() {  # scan "<nhãn>" "<regex>"
  local hits; hits="$(printf '%s\n' "$added" | grep -E -- "$2" || true)"
  [ -n "$hits" ] || return 0
  found=1
  echo "WARN $1: $(printf '%s\n' "$hits" | grep -c .) chỗ"
  printf '%s\n' "$hits" | head -3 | cut -c1-140 | sed 's/^/     /'
}
scan "bỏ qua/khoanh test (.skip/.only/xit)" '\.(skip|only)\(|\b(xit|xdescribe|fit|fdescribe)\(|@pytest\.mark\.skip|@Disabled|@Ignore|#\[ignore\]'
scan "tắt kiểm tra kiểu/lint" '@ts-(ignore|nocheck|expect-error)|eslint-disable|# type: ignore|# noqa|@Suppress(Lint|Warnings)|#\[allow\(|swiftlint:disable|// nolint'
scan "kiểu any" '(:|as|<)[[:space:]]*any\b'
scan "nuốt lỗi (catch/except rỗng)" 'catch[[:space:]]*(\([^)]*\))?[[:space:]]*\{[[:space:]]*\}|except[^:]*:[[:space:]]*pass|\.catch\([[:space:]]*\(\)[[:space:]]*=>[[:space:]]*\{?[[:space:]]*\}?[[:space:]]*\)'
scan "TODO/FIXME/HACK mới" '\b(TODO|FIXME|HACK|XXX)\b'
scan "log gỡ lỗi còn sót" '\bconsole\.log\(|\bprint\(f?["'"'"']debug|\bdebugger\b|\bdbg!\('
scan "chữ giống key/secret" '(api[_-]?key|secret|passw(or)?d|token)[[:space:]]*[:=][[:space:]]*["'"'"'][^"'"'"']{8,}|BEGIN [A-Z ]*PRIVATE KEY|oc_sk_|ghp_[A-Za-z0-9]{20}|sk-[A-Za-z0-9]{20}'
# Dòng xoá: assert/expect/test bị bỏ
removed_tests="$(g diff -U0 "$b" | grep -E '^-[^-]' | grep -Ec '\b(assert|expect|XCTAssert|assertEquals|it\(|test\(|def test_|#\[test\])' || true)"
added_tests="$(printf '%s\n' "$added" | grep -Ec '\b(assert|expect|XCTAssert|assertEquals|it\(|test\(|def test_|#\[test\])' || true)"
if [ "${removed_tests:-0}" -gt 0 ]; then found=1; echo "WARN xoá $removed_tests dòng test/assert (thêm $added_tests)"; fi
files="$(g diff --name-only "$b")"
src="$(printf '%s\n' "$files" | grep -Ev '(^|/)(tests?|__tests__|spec|e2e)/|\.(test|spec)\.|_test\.|(^|/)test_|\.(md|txt|json|ya?ml|lock|toml)$|^docs/' | grep -c . || true)"
tst="$(printf '%s\n' "$files" | grep -Ec '(^|/)(tests?|__tests__|spec|e2e)/|\.(test|spec)\.|_test\.|(^|/)test_' || true)"
if [ "${src:-0}" -gt 0 ] && [ "${tst:-0}" = 0 ]; then found=1; echo "WARN đổi $src file code nhưng không đổi file test nào"; fi
ci_files="$(printf '%s\n' "$files" | grep -E '^\.github/workflows/|\.gitlab-ci|(^|/)\.ocgo/|(jest|vitest|playwright|pytest|tsconfig|\.eslintrc|eslint\.config|ruff|mypy)[^/]*$' || true)"
if [ -n "$ci_files" ]; then found=1; echo "WARN đụng CI hoặc cấu hình kiểm: $(printf '%s' "$ci_files" | tr '\n' ' ' | cut -c1-160)"; fi
locks="$(printf '%s\n' "$files" | grep -E '(package-lock\.json|pnpm-lock\.yaml|yarn\.lock|Cargo\.lock|poetry\.lock|uv\.lock|go\.sum|Podfile\.lock)$' || true)"
manifests="$(printf '%s\n' "$files" | grep -Ec '(package\.json|Cargo\.toml|pyproject\.toml|go\.mod|Podfile|build\.gradle(\.kts)?)$' || true)"
if [ -n "$locks" ] && [ "${manifests:-0}" = 0 ]; then found=1; echo "WARN lockfile đổi mà manifest không đổi: $(printf '%s' "$locks" | tr '\n' ' ')"; fi
big="$(g diff --numstat "$b" | awk '$1=="-"{print $3}')"
if [ -n "$big" ]; then found=1; echo "WARN thêm/sửa file nhị phân: $(printf '%s' "$big" | tr '\n' ' ' | cut -c1-160)"; fi
[ "$found" = 1 ] || echo "PASS không thấy đường tắt hay rủi ro theo mẫu"
