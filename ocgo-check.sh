#!/usr/bin/env bash
# ocgo-check — built-in checks the master can put in the brief's "## Checks" section.
# Each check prints one PASS/FAIL line and exits 0/1. Run inside the code directory (worktree).
#
#   ocgo-check ci-green [WORKFLOW]        every CI run of the HEAD commit (or only WORKFLOW, e.g. android.yml) is finished and successful.
#                                         If not finished it FAILs and prints the `gh run watch` command to wait; it never waits itself.
#   ocgo-check pushed                     the current branch is pushed and origin matches HEAD.
#   ocgo-check pr [BASE]                  an open PR exists from the current branch (into BASE if given) and its head matches HEAD.
#   ocgo-check clean                      no uncommitted changes.
#   ocgo-check commits-conventional [BASE] every commit since BASE (default main) follows Conventional Commits.
#   ocgo-check no-diff-outside GLOB...    the diff against the run's base commit (OCGO_BASE_COMMIT, else origin/main) only touches paths matching GLOB (e.g. 'android/**').
set -uo pipefail
cmd="${1:-}"; shift || true
head="$(git rev-parse HEAD 2>/dev/null)" || { echo "FAIL ocgo-check: not a git repo"; exit 1; }
branch="$(git branch --show-current)"
ok() { echo "PASS $*"; exit 0; }
no() { echo "FAIL $*"; exit 1; }
# Base for diffs: explicit argument > OCGO_BASE_COMMIT (the commit the worker branch started from) > origin/main > main.
base_ref() { local b="${1:-}"; [ -n "$b" ] && { echo "$b"; return; }; [ -n "${OCGO_BASE_COMMIT:-}" ] && git cat-file -e "$OCGO_BASE_COMMIT^{commit}" 2>/dev/null && { echo "$OCGO_BASE_COMMIT"; return; }; git rev-parse --verify -q origin/main >/dev/null && echo origin/main || echo main; }

case "$cmd" in
  ci-green)
    wf="${1:-}"
    args=(run list --commit "$head" --json databaseId,name,workflowName,status,conclusion,url --limit 50)
    [ -n "$wf" ] && args+=(--workflow "$wf")
    out="$(gh "${args[@]}" -q '.[] | [.databaseId, .workflowName, .status, (.conclusion // "-"), .url] | @tsv' 2>&1)" || no "ci-green: gh error: ${out:0:150}"
    [ -n "$out" ] && [ "${out:0:1}" != "[" ] || no "ci-green: no CI run for ${head:0:8}${wf:+ ($wf)}. Did you push and run 'gh workflow run $wf --ref $branch'?"
    bad=0; pend=0
    while IFS=$'\t' read -r id name st concl url; do
      if [ "$st" != completed ]; then pend=1; echo "     running: $name ($st) -> wait with: gh run watch $id"
      elif [ "$concl" != success ]; then bad=1; echo "     $name: $concl $url"; fi
    done <<< "$out"
    [ "$bad" = 0 ] || no "ci-green: a CI run is not successful for ${head:0:8}"
    [ "$pend" = 0 ] || no "ci-green: CI for ${head:0:8} is not finished"
    ok "ci-green: every CI run for ${head:0:8}${wf:+ ($wf)} succeeded"
    ;;
  pushed)
    [ -n "$branch" ] || no "pushed: detached HEAD"
    remote="$(git ls-remote origin "refs/heads/$branch" 2>/dev/null | cut -f1)"
    [ -n "$remote" ] || no "pushed: branch $branch is not on origin"
    [ "$remote" = "$head" ] || no "pushed: origin/$branch = ${remote:0:8}, HEAD = ${head:0:8}"
    ok "pushed: origin/$branch matches HEAD ${head:0:8}"
    ;;
  pr)
    want="${1:-}"
    info="$(gh pr view "$branch" --json number,state,baseRefName,headRefOid,url -q '[.number,.state,.baseRefName,.headRefOid,.url]|@tsv' 2>&1)" || no "pr: no PR for branch $branch"
    IFS=$'\t' read -r num state baseb hoid url <<< "$info"
    [ "$state" = OPEN ] || no "pr: PR #$num is $state"
    [ -z "$want" ] || [ "$baseb" = "$want" ] || no "pr: PR #$num targets $baseb, expected $want"
    [ "$hoid" = "$head" ] || no "pr: PR #$num head is ${hoid:0:8}, HEAD is ${head:0:8} (not pushed?)"
    ok "pr: #$num OPEN into $baseb, matches HEAD ($url)"
    ;;
  clean)
    n="$(git status --porcelain | wc -l | tr -d ' ')"
    [ "$n" = 0 ] || no "clean: $n uncommitted file(s)"
    ok "clean: no uncommitted changes"
    ;;
  commits-conventional)
    b="$(base_ref "${1:-}")"
    badc="$(git log --format=%s "$b..HEAD" | grep -Ev '^(feat|fix|docs|style|refactor|perf|test|build|ci|chore|revert)(\([^)]+\))?!?: .+' || true)"
    [ -z "$badc" ] || no "commits-conventional: non-conventional commits: $(printf '%s' "$badc" | head -3 | tr '\n' ';')"
    ok "commits-conventional: every commit since $b is conventional"
    ;;
  no-diff-outside)
    [ $# -gt 0 ] || no "no-diff-outside: at least one GLOB is required"
    b="$(base_ref "")"; outside=""
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      hit=0; for g in "$@"; do
        # shellcheck disable=SC2053
        if [[ "$f" == $g ]]; then hit=1; break; fi
      done
      [ "$hit" = 1 ] || outside+="$f "
    done < <(git diff --name-only "$b...HEAD")
    [ -z "$outside" ] || no "no-diff-outside: touched files outside scope: ${outside:0:200}"
    ok "no-diff-outside: diff only within $*"
    ;;
  ""|-h|--help) awk 'NR>1 && /^#/{print; next} NR>1{exit}' "${BASH_SOURCE[0]}"; exit 0 ;;
  *) no "ocgo-check: unknown check '$cmd' (see --help)" ;;
esac
