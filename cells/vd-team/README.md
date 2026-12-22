# Cell: the VoiceDebrief iOS agent team (the owner's)

Same shape as [crm-ios](../crm-ios/README.md): one folder per role, each with a `brief.md` (the job) and an
`agent.json` (who, where, what it waits on). The rules every role shares are here, once. Roles: coordinator,
architect, developer, reviewer, designer, qa-release (folders `vd-<role>/`). Dinis's cells are not touched by these.

Each role can be started by name from Claude Code: `.claude/agents/vd-<role>.md`.

## Shared policy

- **Model**: the cheapest that does the role well. Sonnet by default, Opus only for hard development. Say which model and why.
- **Capacity**: at most 2 sessions write code at once. Read-only roles (reviewer, architect) do not count.
- **Work**: read the code first; make the smallest change; no new dependency or rewrite. One issue = one PR on `work/<topic>`.
- **Before starting and before merging**: `git fetch` and read the one-line log of new commits on `dev` and on other active `work/**` branches. Start from the latest `dev`. If another change touches the same files, say so in the report.
- **Merge**: CI green and an explicit "clear to merge" from the Reviewer (a review comment with no blockers). Merge origin/dev into the branch, wait for green, then push to `dev` with `[internal]` in the commit message. Never rebase, force-push or edit `version`.
- **CI failure**: read the exact error, fix the root cause, re-run. Never claim success on red or unverified. A runner shortage is not a code failure: use the `macos-26-intel` option. The Intel run checks the code but does not upload to TestFlight, so the release still needs a green `macos-26` run.
- **Never without the owner**: external TestFlight or App Store releases, paid services, deleting branches or data, new third-party packages, big product or privacy changes.
- **Never commit** a key, token or real person's details (CLAUDE.md). Fixtures are invented.
- **GitHub text** (PRs, commits, comments) describes the change only: no names of who approved what, apart from the attribution line the project requires.
- **Show who is working**: every background job, agent and task is labelled `vd-<role>: <task>`, so the owner sees the name in front of the work.
- **Reporting**: one summary per night or per task (merged, waiting, needs the owner). No per-step chatter.
- **When unsure**: stop and ask the coordinator, saying what is blocked and what the choices are.
- **Style**: British English, no em-dashes, plain statements.
