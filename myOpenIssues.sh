#!/bin/bash

# Lists every open GitHub issue you opened, across all repositories.
# Pull requests are not included. Read-only: it changes nothing on GitHub.
# Issues are grouped by repository; the most recently updated comes first.
#
# Usage:
#   ./myOpenIssues.sh             issues you opened
#   ./myOpenIssues.sh --assigned  issues assigned to you
#
# Needs: gh (logged in, see `gh auth status`)
#
# Last modified by: Danny Garcia
# Last modified on: 2026-12-21

set -euo pipefail

filter="author"
label="opened by"

case "${1:-}" in
    "") ;;
    --assigned) filter="assignee"; label="assigned to" ;;
    -h|--help) sed -n '3,12s/^# \{0,1\}//p' "$0"; exit 0 ;;
    *) echo "Error: unknown option '$1' (try --help)" >&2; exit 2 ;;
esac

if ! command -v gh >/dev/null; then
    echo "Error: gh (GitHub CLI) is not installed." >&2
    exit 1
fi

if ! user=$(gh api user --jq .login); then
    echo "Error: could not reach GitHub. Check 'gh auth status'." >&2
    exit 1
fi

# GitHub's search returns at most 1,000 results.
limit=1000

rows=$(gh search issues "--${filter}=${user}" --state=open --sort=updated --limit "$limit" \
    --json repository,number,title,url,createdAt,updatedAt,commentsCount \
    --jq 'group_by(.repository.nameWithOwner)
          | sort_by(map(.updatedAt) | max) | reverse | .[]
          | "\n\(.[0].repository.nameWithOwner) (\(length))",
            (sort_by(.updatedAt) | reverse | .[]
             | "  #\(.number)  \(.title)\n      opened \(.createdAt[0:10]) | updated \(.updatedAt[0:10]) | comments: \(.commentsCount)\n      \(.url)")')

total=$(grep -c '^  #' <<< "$rows" || true)
repos=$(grep -c '^[^ ]' <<< "$rows" || true)

echo "Open GitHub issues ${label} ${user}"
echo "$rows"
echo ""
echo "Total: ${total} open issues in ${repos} repositories"

if [ "$total" -ge "$limit" ]; then
    echo "Note: GitHub shows only the first ${limit} results, so some may be missing."
fi
