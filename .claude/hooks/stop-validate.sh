#!/usr/bin/env bash
# Stop hook: before the agent says it is done, run the repository gate if there is work to check.
# Exit 2 sends the failure back to the agent. Skipped on the second pass (stop_hook_active) so it cannot loop.
cd "${CLAUDE_PROJECT_DIR:-.}" || exit 0
input=$(cat)
case "$input" in *'"stop_hook_active":true'*|*'"stop_hook_active": true'*) exit 0 ;; esac
command -v node >/dev/null 2>&1 || exit 0
[ -f website/admin/validate.mjs ] || exit 0
# Only when something changed: uncommitted files, or commits not yet on origin/dev.
if [ -z "$(git status --porcelain 2>/dev/null)" ] && [ -z "$(git log origin/dev..HEAD --oneline 2>/dev/null)" ]; then exit 0; fi
if ! out=$(node website/admin/validate.mjs 2>&1); then
  printf 'validate.mjs failed. Fix this before finishing:\n%s\n' "$out" >&2
  exit 2
fi
exit 0
