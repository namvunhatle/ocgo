#!/usr/bin/env bash
# review-scan — the mechanical part of review, so the master only reads a short conclusion.
# Usage: review-scan.sh <code dir> <base commit> <result.md>
# Prints two sections: claims in result.md checked against git/GitHub, and shortcuts/risks in the diff.
# Lines start with PASS / WARN / FAIL; at most 3 examples per kind, with file:line so the master can open the exact spot.
set -uo pipefail
code="$1"; b="$2"; res="$3"
g() { git -C "$code" "$@"; }
field() { { sed -n "s/^$1:[[:space:]]*//p" "$res" 2>/dev/null || true; } | tail -1 | tr -d '`' | awk '{print $1}'; }

echo "== Claims vs reality"
head="$(g rev-parse HEAD)"; cur_branch="$(g branch --show-current)"
c="$(field commit)"; br="$(field branch)"; ci="$(field ci)"; pr="$(field pr)"
if [ -z "$c" ] || [ "$c" = "-" ]; then echo "WARN no commit claimed"
elif ! g cat-file -e "$c^{commit}" 2>/dev/null; then echo "FAIL commit $c does not exist"
elif ! g merge-base --is-ancestor "$c" HEAD; then echo "FAIL commit $c is not on the current branch"
elif [ "$(g rev-parse "$c")" != "$head" ]; then echo "WARN claimed commit $c is not HEAD (${head:0:8}): later commits exist"
else echo "PASS commit $c = HEAD"; fi
if [ -n "$br" ] && [ "$br" != "-" ] && [ "$br" != "$cur_branch" ]; then echo "FAIL claimed branch $br, actually on $cur_branch"; fi
has_origin=0; g remote get-url origin >/dev/null 2>&1 && has_origin=1
if [ "$has_origin" = 1 ] && [ -n "$cur_branch" ]; then
  remote="$(g ls-remote origin "refs/heads/$cur_branch" 2>/dev/null | cut -f1)"
  if [ -z "$remote" ]; then echo "INFO branch $cur_branch not pushed"
  elif [ "$remote" = "$head" ]; then echo "PASS origin/$cur_branch matches HEAD"
  else echo "WARN origin/$cur_branch = ${remote:0:8}, HEAD = ${head:0:8}"; fi
fi
if [ -n "$ci" ] && [ "$ci" != "-" ]; then
  id="$(printf '%s' "$ci" | sed -n 's|.*/actions/runs/\([0-9]*\).*|\1|p')"
  if [ -z "$id" ]; then echo "WARN unrecognized CI link: $ci"
  else
    info="$(cd "$code" && gh run view "$id" --json headSha,status,conclusion,workflowName -q '[.headSha,.status,(.conclusion // "-"),.workflowName]|@tsv' 2>/dev/null)"
    if [ -z "$info" ]; then echo "WARN cannot read CI run $id"
    else
      IFS=$'\t' read -r sha st concl wf <<< "$info"
      if [ "$sha" != "$head" ]; then echo "FAIL CI run $id ($wf) ran on ${sha:0:8}, not HEAD ${head:0:8}"
      elif [ "$st" != completed ]; then echo "WARN CI run $id ($wf) not finished: $st"
      elif [ "$concl" != success ]; then echo "FAIL CI run $id ($wf): $concl"
      else echo "PASS CI run $id ($wf) succeeded on HEAD"; fi
    fi
  fi
fi
if [ -n "$pr" ] && [ "$pr" != "-" ]; then
  n="${pr#\#}"
  info="$(cd "$code" && gh pr view "$n" --json state,headRefName,headRefOid -q '[.state,.headRefName,.headRefOid]|@tsv' 2>/dev/null)"
  if [ -z "$info" ]; then echo "FAIL PR #$n not found"
  else
    IFS=$'\t' read -r st hb hoid <<< "$info"
    if [ "$hb" != "$cur_branch" ]; then echo "FAIL PR #$n is from branch $hb, not $cur_branch"
    elif [ "$hoid" != "$head" ]; then echo "WARN PR #$n head ${hoid:0:8} differs from HEAD ${head:0:8}"
    else echo "PASS PR #$n ($st) matches HEAD"; fi
  fi
fi
dirty="$(g status --porcelain | wc -l | tr -d ' ')"
[ "$dirty" = 0 ] || echo "WARN $dirty uncommitted file(s)"

echo "== Shortcuts / risks in the diff"
found=0
# Added lines: print "file:line: content" for each pattern.
added="$(g diff -U0 "$b" | awk '
  /^\+\+\+ /{f=substr($0,7); next}
  /^@@/{split($3,a,","); n=substr(a[1],2)+0; next}
  /^\+/{print f ":" n ": " substr($0,2); n++}')"
scan() {  # scan "<label>" "<regex>"
  local hits; hits="$(printf '%s\n' "$added" | grep -E -- "$2" || true)"
  [ -n "$hits" ] || return 0
  found=1
  echo "WARN $1: $(printf '%s\n' "$hits" | grep -c .) places"
  printf '%s\n' "$hits" | head -3 | cut -c1-140 | sed 's/^/     /'
}
scan "skipped/focused tests (.skip/.only/xit)" '\.(skip|only)\(|\b(xit|xdescribe|fit|fdescribe)\(|@pytest\.mark\.skip|@Disabled|@Ignore|#\[ignore\]'
scan "disabled type/lint checks" '@ts-(ignore|nocheck|expect-error)|eslint-disable|# type: ignore|# noqa|@Suppress(Lint|Warnings)|#\[allow\(|swiftlint:disable|// nolint'
scan "any type" '(:|as|<)[[:space:]]*any\b'
scan "swallowed errors (empty catch/except)" 'catch[[:space:]]*(\([^)]*\))?[[:space:]]*\{[[:space:]]*\}|except[^:]*:[[:space:]]*pass|\.catch\([[:space:]]*\(\)[[:space:]]*=>[[:space:]]*\{?[[:space:]]*\}?[[:space:]]*\)'
scan "new TODO/FIXME/HACK" '\b(TODO|FIXME|HACK|XXX)\b'
scan "leftover debug logging" '\bconsole\.log\(|\bprint\(f?["'"'"']debug|\bdebugger\b|\bdbg!\('
scan "key/secret-like strings" '(api[_-]?key|secret|passw(or)?d|token)[[:space:]]*[:=][[:space:]]*["'"'"'][^"'"'"']{8,}|BEGIN [A-Z ]*PRIVATE KEY|oc_sk_|ghp_[A-Za-z0-9]{20}|sk-[A-Za-z0-9]{20}'
# Removed lines: dropped assert/expect/test
removed_tests="$(g diff -U0 "$b" | grep -E '^-[^-]' | grep -Ec '\b(assert|expect|XCTAssert|assertEquals|it\(|test\(|def test_|#\[test\])' || true)"
added_tests="$(printf '%s\n' "$added" | grep -Ec '\b(assert|expect|XCTAssert|assertEquals|it\(|test\(|def test_|#\[test\])' || true)"
if [ "${removed_tests:-0}" -gt 0 ]; then found=1; echo "WARN removed $removed_tests test/assert line(s) (added $added_tests)"; fi
files="$(g diff --name-only "$b")"
src="$(printf '%s\n' "$files" | grep -Ev '(^|/)(tests?|__tests__|spec|e2e)/|\.(test|spec)\.|_test\.|(^|/)test_|\.(md|txt|json|ya?ml|lock|toml)$|^docs/' | grep -c . || true)"
tst="$(printf '%s\n' "$files" | grep -Ec '(^|/)(tests?|__tests__|spec|e2e)/|\.(test|spec)\.|_test\.|(^|/)test_' || true)"
if [ "${src:-0}" -gt 0 ] && [ "${tst:-0}" = 0 ]; then found=1; echo "WARN changed $src code file(s) but no test file"; fi
ci_files="$(printf '%s\n' "$files" | grep -E '^\.github/workflows/|\.gitlab-ci|(^|/)\.ocgo/|(jest|vitest|playwright|pytest|tsconfig|\.eslintrc|eslint\.config|ruff|mypy)[^/]*$' || true)"
if [ -n "$ci_files" ]; then found=1; echo "WARN touched CI or check config: $(printf '%s' "$ci_files" | tr '\n' ' ' | cut -c1-160)"; fi
locks="$(printf '%s\n' "$files" | grep -E '(package-lock\.json|pnpm-lock\.yaml|yarn\.lock|Cargo\.lock|poetry\.lock|uv\.lock|go\.sum|Podfile\.lock)$' || true)"
manifests="$(printf '%s\n' "$files" | grep -Ec '(package\.json|Cargo\.toml|pyproject\.toml|go\.mod|Podfile|build\.gradle(\.kts)?)$' || true)"
if [ -n "$locks" ] && [ "${manifests:-0}" = 0 ]; then found=1; echo "WARN lockfile changed but manifest did not: $(printf '%s' "$locks" | tr '\n' ' ')"; fi
big="$(g diff --numstat "$b" | awk '$1=="-"{print $3}')"
if [ -n "$big" ]; then found=1; echo "WARN added/changed binary file(s): $(printf '%s' "$big" | tr '\n' ' ' | cut -c1-160)"; fi
[ "$found" = 1 ] || echo "PASS no shortcuts or risks found by pattern"
