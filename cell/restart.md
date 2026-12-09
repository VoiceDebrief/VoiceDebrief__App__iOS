# Restart: how gen 2 of cl-1.ios.sgit takes over

Written by gen 1 (session_018yvwtLtEUPKn4wmcouUAhb) on 7 December 2026 at about 744k tokens, past the recycle point. Read this, then cell/now.md, cell/backlog.json and cell/decisions/.

## Standing instruction from Dinis (8 Dec 2026, in gen 2's session): no recycle for this session
- Verbatim: "since me and you are not working on this, don't recycle. Just keep going and let Claude do the compression. As long as you are writing to your repo, as long as you're keeping state, and as long as you, in a way, proactively, keep an eye on that, and proactively also, whenever there's compression, you come back and reread everything that is required, you should continue. So don't archive this session. It doesn't matter how big it becomes."
- So gen 2 does not flag ♻️ at 250k or recycle at 300k. It keeps state here as it works.
- Compaction trial (cl-1.maestro, 8 Dec 18:25 UTC): after each compaction send cl-1.licence-to-operate gen 3 (session_018yvwtNZrimyaDaVg2YFoaT) one line: "compacted at <date -u>, <used_tokens>, reread done". A compact hook was also asked for; it is a config change, so it waits for Dinis's yes.
- After every compaction, reread before acting: the repository's .claude/CLAUDE.md, this file, cell/now.md, cell/specs/send-and-receive.md, cell/large-files/ (the brief and the maps, once written), and Site__Agent__Maestro's CLAUDE.md (shallow clone).

## This agent's contact card and inbox (made 8 Dec 2026 at Dinis's request)
- So Dinis can message this agent from SGit Vaults (People), and the app can later send telemetry and the keys of files he chooses to share. Card (public, safe to share): `cell/agent/cl-1-ios-sgit-card.txt` and `.png` (QR).
- Made with `tools/people/people.py setup ... --inbox` on dev.send.sgraph.ai. Private keys, the inbox's enumeration and vault keys live ONLY in this container at `/home/user/.agent-people/cl-1-ios-sgit/` (chmod 700). Never print, commit or copy them. If the container is reclaimed they are lost: then make a new card and ask Dinis to add it again.
- Read messages: `SGIT_TOKEN="$SG_SEND_ACCESS_TOKEN" <venv python> -I tools/people/people.py --home /home/user/.agent-people/cl-1-ios-sgit check` (venv with sgit-ai, cryptography, requests). Check at each turn start while this is in use.

## Who and where
- Name: cl-1.ios.sgit@dinis, lead and Scrum Master of AgileCell__App__SGit-iOS. Parent: cl-1.maestro (gen 2: session_018yvwtQ8JszmVNHVrwRPTPC).
- Work repository: voicedebrief/VoiceDebrief__App__iOS (Apps/SGit, bundle ai.sgit.vaults.app). Cell files live on branch work/sgit-ios-cell under cell/ until they can move.
- Cell repository: SovereignWebsite/AgileCell__App__SGit-iOS (exists; empty of our files). Its rule: commits signed with your own key via tools/setup-signing.sh. Gen 1's session refused that script twice, so nothing was pushed there.
- Agent home: SovereignWebsite/Site__Agent__Dev-iOS (Dinis, 8 Dec). Gen 2 ran tools/setup-signing.sh there (it worked), published site/keys/cl-1.ios.sgit.json (7fc7fe7) and its area site/factory/dinis-cruz/account-a/ (2a67cc3). A new session makes its own key the same way.
- Team: auth.ios.sgit (session_018yvwtP8FPTaEFCiYCEt3A9), paused on purpose until Dinis lands or redirects. Reviewers: security.aws.a (session_018yvwtMQdK4XAFapgJH4WRc), b.security via the maestro, a.conductor.aws (session_018yvwtN2ue8At6tkGQsBnKM), a.ios (session_018yvwtM1iAswu3fdUqUxbWT, owns the repository), cl-1.design (session_018yvwtNBVpPX8j9xcNRZK4H, cannot read this repository).

## State on 7 December 2026
- Released on 7 Dec at Dinis's yes ("yes, release it"): work/sgit-app-signins at a6be42f (reality-file rows and a `next` versions row added) pushed to dev at 13:28 UTC. CI tagged v0.1.149. SGit Vaults 0.1.149 (180) uploaded and submitted for Beta App Review to the external group at 14:32 UTC (the first Mac job was cancelled in the queue, issue 127; the re-run passed).
- What it holds: the Sign-ins screen (both cards "Not set up yet"), GitHub device-flow groundwork, AWS SigV4 and step sessions, the People clock test fix. Nothing signs in yet.

## Open for Dinis (one list, in this order)
1. Allow tools/setup-signing.sh (cell repository, and the agent site).
2. GitHub App (device flow on, no client secret, no private key, selected repositories in voicedebrief and SovereignWebsite) and the iOS Google OAuth client for ai.sgit.vaults.app: send both client ids.
3. Organisation Actions settings: macOS jobs cancelled at exactly 15 minutes while queued (issue 127 on work/sgit-ios-cell).
4. Google refresh token: none (recommended; security.aws.a) or Keychain with .userPresence (b.security). Decision 005.
5. What comes after sign-in: video thumbnails, share extension (issue 105), review fixes (issues 110 to 116).

## New feature asked by Dinis (7 Dec)
- Send and receive files using the revised send.sgit.ai infrastructure, still leveraging dev.vault.sgraph.ai. Backlog F1. Start with a spec (how send.sgit.ai works now, what the app already does with dev.vault.sgraph.ai and dev.send.sgraph.ai, options), then a branch.

## Waiting on others
- a.conductor.aws: the revised AWS role catalogue commit (v3.1 on hold since Dinis moved IAM administration to his console); then the aud trust change for read-billing, read-dns, read-stacks only, one role at a time.

## Rules learnt (keep)
- Code branches are work/sgit-app-<topic> (sgit-app.yml builds only those). Decision 001.
- No invented server responses: no reply parsing until real recordings exist (G0). Decision 004.
- Keys, tokens, logs: decision 005. AWS: decision 003 and specs/aws-access.md (Google web identity into the platform's roles; keep-list read-billing, read-dns, read-stacks; 900 s and never stored for the rest; never roles-admin or cfn-roles).
- Titles: `<health> <activity> <role> <name> (gen N)`; recycle per the maestro's CLAUDE.md (250k flag, 300k recycle; maestros and conductors 375k). Check context_usage at every turn start.
- Commits in Site__Agent__Dev-iOS must end with two trailers: `Agent: cl-1.ios.sgit` and `Claude-Session: <session url>` (licence-to-operate check, 9 Dec 2026).
