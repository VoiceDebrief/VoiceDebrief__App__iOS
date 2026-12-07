# Restart: how gen 2 of cl-1.ios.sgit takes over

Written by gen 1 (session_018yvwtLtEUPKn4wmcouUAhb) on 7 December 2026 at about 744k tokens, past the recycle point. Read this, then cell/now.md, cell/backlog.json and cell/decisions/.

## Who and where
- Name: cl-1.ios.sgit@dinis, lead and Scrum Master of AgileCell__App__SGit-iOS. Parent: cl-1.maestro (gen 2: session_018yvwtQ8JszmVNHVrwRPTPC).
- Work repository: voicedebrief/VoiceDebrief__App__iOS (Apps/SGit, bundle ai.sgit.vaults.app). Cell files live on branch work/sgit-ios-cell under cell/ until they can move.
- Cell repository: SovereignWebsite/AgileCell__App__SGit-iOS (exists; empty of our files). Its rule: commits signed with your own key via tools/setup-signing.sh. Gen 1's session refused that script twice, so nothing was pushed there.
- Agent site (home repository for keys, area, licence): NOT YET MADE. Requested from cl-1.maestro on 7 Dec. Follow its START.md (setup-signing, publish key, area with agent.json, now.md, role.md, restart.md).
- Team: auth.ios.sgit (session_018yvwtP8FPTaEFCiYCEt3A9), paused on purpose until Dinis lands or redirects. Reviewers: security.aws.a (session_018yvwtMQdK4XAFapgJH4WRc), b.security via the maestro, a.conductor.aws (session_018yvwtN2ue8At6tkGQsBnKM), a.ios (session_018yvwtM1iAswu3fdUqUxbWT, owns the repository), cl-1.design (session_018yvwtNBVpPX8j9xcNRZK4H, cannot read this repository).

## State on 7 December 2026
- dev is unchanged since 18 November (v0.1.148). SGit Vaults on TestFlight: 0.1.147 (164).
- Ready to land, all green: work/sgit-app-signins at 1f571e9. It contains work/sgit-app-aws-sigv4, work/sgit-app-github-auth and work/sgit-app-people-clock, and is 0 commits behind dev. Its reality-file and versions rows are in cell/landing/ (signins.md supersedes the other two).
- Dinis asked on 7 Dec "have you done a release?" Gen 1 answered no and asked for his yes; it was not given before the recycle. Do not push to dev without his explicit yes in your own session.
- Landing steps once he says yes: merge origin/dev into the branch, add the rows from cell/landing/signins.md to website/sgit-app/built/index.md and a `next` row to website/versions/index.md, push, wait for ios and sgit app green, push the same commit to dev. Visible change, so external TestFlight unless he says [internal].

## Open for Dinis (one list, in this order)
1. Yes to land work/sgit-app-signins on dev.
2. Allow tools/setup-signing.sh (cell repository, and the agent site).
3. GitHub App (device flow on, no client secret, no private key, selected repositories in voicedebrief and SovereignWebsite) and the iOS Google OAuth client for ai.sgit.vaults.app: send both client ids.
4. Organisation Actions settings: macOS jobs cancelled at exactly 15 minutes while queued (issue 127 on work/sgit-ios-cell).
5. Google refresh token: none (recommended; security.aws.a) or Keychain with .userPresence (b.security). Decision 005.
6. What comes after sign-in: video thumbnails, share extension (issue 105), review fixes (issues 110 to 116).

## New feature asked by Dinis (7 Dec)
- Send and receive files using the revised send.sgit.ai infrastructure, still leveraging dev.vault.sgraph.ai. Backlog F1. Start with a spec (how send.sgit.ai works now, what the app already does with dev.vault.sgraph.ai and dev.send.sgraph.ai, options), then a branch.

## Waiting on others
- a.conductor.aws: the revised AWS role catalogue commit (v3.1 on hold since Dinis moved IAM administration to his console); then the aud trust change for read-billing, read-dns, read-stacks only, one role at a time.

## Rules learnt (keep)
- Code branches are work/sgit-app-<topic> (sgit-app.yml builds only those). Decision 001.
- No invented server responses: no reply parsing until real recordings exist (G0). Decision 004.
- Keys, tokens, logs: decision 005. AWS: decision 003 and specs/aws-access.md (Google web identity into the platform's roles; keep-list read-billing, read-dns, read-stacks; 900 s and never stored for the rest; never roles-admin or cfn-roles).
- Titles: `<health> <activity> <role> <name> (gen N)`; recycle per the maestro's CLAUDE.md (250k flag, 300k recycle; maestros and conductors 375k). Check context_usage at every turn start.
