#!/bin/sh
set -u

review="${LEADER_REVIEW:-review-pr}"
number="${1:-}"

if ! command -v "$review" >/dev/null 2>&1; then
  echo "leader: $review is not on your PATH. Install your team's review-pr, or name it in LEADER_REVIEW."
  exit 1
fi
top=$(git rev-parse --show-toplevel 2>/dev/null) || {
  echo "leader: $(pwd) is not inside a git repository."
  exit 1
}
cd "$top"

while :; do
  if [ -z "$number" ]; then
    echo "Open pull requests of $(basename "$top"):"
    gh pr list --limit 30 || echo "  (gh could not list them)"
    echo
    printf 'Pull request to review (Enter leaves): '
    read -r number || exit 0
    number="${number#\#}"
    [ -n "$number" ] || exit 0
  fi
  case "$number" in
    *[!0-9]*)
      echo "Not a pull request number: $number"
      ;;
    *)
      "$review" "$number" || echo "leader: $review ended with $?."
      ;;
  esac
  number=""
  echo
done
