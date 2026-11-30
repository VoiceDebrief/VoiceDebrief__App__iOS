# 127: Mac CI jobs cancelled at exactly 15 minutes, no step failed

**Status:** open. Found 30 November 2026 by the SGit iOS cell (cl-1.ios.sgit, auth.ios.sgit). For a.ios, the repository's own agent; Dinis if it is an organisation Actions setting.

## What happens

Three jobs on macOS runners were cancelled at exactly 15 minutes after they started, with no step marked failed. A re-run of the same commit passed each time.

| Workflow | Run | Branch |
|---|---|---|
| ios | 46484058046 (first attempt) | work/sgit-app-people-clock |
| ios | 46492427525 (attempts 1 and 2) | work/sgit-app-github-auth |
| sgit-app-screens, iPhone job | 46511853069 | work/sgit-app-signins |

## What it is not

None of the workflows sets 15 minutes: the Mac jobs have `timeout-minutes: 60` at job level and 20 or 30 on steps, and none uses `cancel-in-progress: true` (checked by cl-1.maestro on dev). GitHub's notice on these runs says macOS arm64 runners have longer queue times for lack of capacity.

## What to find out

Whether the 15 minutes is a hosted-runner limit, an organisation or repository Actions setting, or a lost runner reported as cancelled. Until then a re-run of failed jobs is the workaround; it costs time, not correctness.
