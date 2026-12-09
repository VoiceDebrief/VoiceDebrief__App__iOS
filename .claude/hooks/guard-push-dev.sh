#!/usr/bin/env bash
# PreToolUse hook (Bash). Opt-in: active only when VD_INTERNAL_ONLY=1 is set in the environment.
# Blocks a push to dev when the tip commit message lacks [internal], so an agent cannot start a
# release build by accident. It checks the tip commit of the local checkout, not the ref being pushed,
# and the dev match also catches refs such as claude/dev (it fails closed). It is a guard, not a lock. Exit 2 blocks the call and shows the message to the agent.
[ "${VD_INTERNAL_ONLY:-}" = "1" ] || exit 0
input=$(cat)
cmd=$(printf '%s' "$input" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{console.log(JSON.parse(s).tool_input.command||"")}catch{}})' 2>/dev/null)
case "$cmd" in
  *"git push"*) ;;
  *) exit 0 ;;
esac
# Pushes to dev: "... dev", "...:dev", "HEAD:dev", or refs/heads/dev
if printf '%s' "$cmd" | grep -Eq '(^|[ :/])dev( |$)'; then
  cd "${CLAUDE_PROJECT_DIR:-.}" || exit 0
  if ! git log -1 --format=%B | grep -qF '[internal]'; then
    echo 'Blocked: a push to dev needs [internal] in the tip commit message (project rule). Amend nothing: add a new commit or merge message that carries it.' >&2
    exit 2
  fi
fi
exit 0
