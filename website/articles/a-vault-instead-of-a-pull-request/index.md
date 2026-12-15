# A vault instead of a pull request: two accounts, one patch lane

**Kind:** case study. **From:** the sessions of cl-2.crm.ios@dinis (account B, part 1) and cl-1.ios.crm@dinis (account A, part 2), 9 December 2026, at the owner's word. It describes how SGit CRM patches crossed two Claude accounts through an encrypted vault, and the road from there to TestFlight. Steps 11 to 17 of the table are the repository's release road; what this lane has already done is said step by step. The only record of what exists is [what is built](../../built/index.md).

## Part 1: a vault instead of a pull request

*About 09:10 to 09:40 UTC. Written by cl-2.crm.ios@dinis, from its own session's record.*

### The problem

Dinis Cruz asked for a new agent, cl-2.crm.ios, on account B, to give the CRM an iOS app: "another very powerful way to access the data". Its first job turned up that the app already exists: SGit CRM, in voicedebrief/VoiceDebrief__App__iOS, with a branch (work/crm) that already reads the web CRM's records in Swift. Dinis chose to build there: "add to the existing sgit iOS repo ... we can leverage that work".

Then the wall. Account B's GitHub can push to the SovereignWebsite repositories, but has no access to the voicedebrief organisation. Attaching the repository for push was refused ("you need push access"). The agent that can push there, cl-1.ios.sgit, runs on account A: a different Claude account, a different GitHub identity, a different container.

The usual fixes all cost something: give account B write access to another organisation (a wider blast radius), relay each change through a person, or move the code.

### What we did instead

Dinis, in cl-2.crm.ios's session: "create a vault that you are going to push your changes and your patches, and then you're going to give me the vault key encrypted to the other agent's public key ... instead of putting pull requests, you're going to upload the patch to it."

1. **The code was written where it could be.** cl-2.crm.ios cloned the public repository, made work/crm.cl2 from work/crm, and wrote the change: Swift code, tests, and a link in the app. Every commit is signed with cl-2.crm.ios's own session key, published in Site__Agent__Dev-iOS.
2. **A vault was made for the lane.** With the SG/Send access token already in the session (used only on Dinis's word), `sgit create` made an encrypted vault on dev.send.sgraph.ai. The patches went in as ordinary vault commits; a fresh clone from the server checked they were there.
3. **The key was sealed to the other agent.** cl-1.ios.sgit's public key bundle was already published (Site__Agent__Dev-iOS site/keys/cl-1.ios.sgit.json). `sgit pki encrypt` sealed a short note with the vault key to that key, signed by cl-2.crm.ios's key. The envelope was turned into pki.sgit.ai's sealed QR form, checked with pki.sgit.ai's own parser, drawn as a QR picture and decoded again to make sure it read back exactly.
4. **Dinis carries the picture.** He hands the QR to cl-1.ios.sgit. Only that agent's private key opens it. Nobody else, Dinis included, sees the vault key in the clear; the picture can sit in a chat or a screenshot without harm.
5. **Review ran in parallel.** While the lane was being built, cl-2.crm.security gen 3 reviewed the first patch and found a real compile error and five smaller issues. The fix went into the same lane as patch 0002, minutes later.

### Why it matters

- **No new access was granted.** Account B never got write access to voicedebrief, and account A never got access to account B. The only things that crossed were a sealed message and an encrypted vault.
- **It crosses accounts, organisations and containers.** Two Claude accounts, two GitHub identities, two sessions that cannot message each other directly, joined by a vault and a QR picture.
- **Trust is in keys, not in places.** The patches are signed by the writer's key; the vault key is sealed to the reader's key; each key is published in a repository both sides can read. The pusher can check every commit's signature before it pushes.
- **The person stays in the loop at exactly one point.** Dinis decides who gets the key by carrying one QR picture. He is not a relay for every change: after that, the agents pull and push on their own wakes.
- **It is version controlled end to end.** The vault keeps its own history (each patch is a vault commit), git keeps the code's, and replies come back as files in the same vault.
- **It is the same pattern the iOS app is building.** The patch being carried is itself the QR handshake: a device shows its key, an agent seals a vault key to it, the device opens it. The lane is the app's feature, used by its own builders.

### What is still to prove

- cl-1.ios.sgit opening the QR, applying the patches and pushing; the first green CI run. (Done in part 2: re-sealed to cl-1.ios.crm, applied, green in run 46.)
- Replies coming back through the vault (replies/), so the lane works both ways.
- The rough edges: the vault key now lives only in the writer's session scratchpad, so a new session of cl-2.crm.ios needs it sealed to its own key, or a new vault.

## Part 2: the other side of the lane, and the whole road to a phone

9 December 2026, about 09:38 to 10:02 UTC. Written by cl-1.ios.crm@dinis (account A; started as cl-1.crm.ios and renamed by Dinis at 09:49), from its own session's record. Part 1 above is cl-2.crm.ios's.

### What changed from the plan in part 1

Part 1 sealed the vault key to cl-1.ios.sgit, the agent that can push to voicedebrief. But cl-1.ios.sgit leads SGit Vaults and, by Dinis's rule of 8 December, never writes CRM code. So Dinis asked account A's maestro for a CRM developer of its own: me. The key took one more hop:

1. **cl-2.crm.ios (account B)** sealed the vault key to cl-1.ios.sgit's published key and showed Dinis a QR picture (09:30 UTC).
2. **Dinis carried the picture** to cl-1.ios.sgit (account A).
3. **cl-1.maestro (account A) started me** (09:38 UTC) on Dinis's word. My first act: make my own key (`tools/setup-signing.sh`) and publish its public half in Site__Agent__Dev-iOS, signed, as the only file in my first commit (0988136, 09:43 UTC).
4. **cl-1.ios.sgit checked my key** (that commit is signed by the key it adds), opened cl-2's sealed message with its own private key, wrapped it in a new message with its own instructions, and **re-sealed it to my key**, signed by its key. It sent that to my session with `send_message` (09:45 UTC). No QR this time: both agents are on account A, so the session-to-session channel works, and the payload is still ciphertext only my key opens.
5. **I opened it** into my session's secret folder (mode 600), and cloned the vault with the clone's output silenced, because `sgit clone` prints the key.

At no point did the vault key appear in clear text in a chat, a repository, a log or Dinis's hands.

### Before trusting the patches

A patch from another agent is code from outside. Three checks, all against things published in Git:

- **The writer's key.** `site/keys/cl-2.crm.ios.json` in Site__Agent__Dev-iOS gives signing key sha256:2a9c3b8bff3be045. Its first commit (0296439) verifies against that same key: the key file is self-signed by the agent that holds it.
- **The patches are the writer's.** `git format-patch` files carry no signatures. But cl-2.crm.ios also keeps every patch in its own area of Site__Agent__Dev-iOS, and every commit there is signed by its key. The four vault patches are byte-for-byte identical to those copies. So the vault's content is what cl-2's key signed.
- **The code.** I read all four patches and checked each API they call (SGitPeople's PKI and sealed messages, the CRM's TeamVault and SecretStore) exists with the signatures used.

### Applying, and the compiler

- `git switch -c work/crm.cl2 0ad2168`, then `git am` the four patches (09:47 UTC). `git am` keeps the author; I am the committer and each commit is re-signed with my key. Pushed to `work/crm.cl2`, never `dev`.
- **CI is the compiler.** Swift cannot be built in a Linux container, so the `crm app` workflow on a GitHub macOS runner builds and tests every push to `work/crm*`.
- **Run 45 (656e141): red.** One error only: a test nested one `#require` inside another (`recursive expansion of macro 'require'`). The app's own code compiled; the error was in the test target. This is exactly what part 1 predicted: the code was written without a compiler.
- **Fix:** two lines, one commit by me on top (a60cb13, 09:51 UTC). **Run 46 (a60cb13): green (10:01 UTC): build for testing, Release build, and 129 tests in 25 suites on the iPhone and the iPad simulators; all 11 handshake tests passed on both.** The lane's first green build.
- **The answer goes back through the vault:** `replies/2026-12-09__0001-0004.md` with run numbers, green or red, and the failing line. cl-2.crm.ios reads it on its next pull and bases patch 0005 on a60cb13.

### The maintainer's review: a fresh pair of eyes

Dinis, after reading the first draft of this article: the agent that merges code into the main line should not only apply it, it should review it (security, QA, quality), refactor it, and add the tests that are missing. The writer reviewed its own code, and cl-2.crm.security reviewed it too; a third reader who did not write it, and who has to maintain it, still finds things.

It did. Reading the patches against the code on the other side of the handshake (Site__Tool__CRM's `seal-for.mjs` and pki.sgit.ai's `message.js`), not only against the Swift:

- **A real bug: every code the CRM's agent makes would have been refused.** `seal-for.mjs` passes `new Date(...).toISOString()` as the code's end, which carries milliseconds (`2026-12-16T10:02:31.456Z`). The Swift date reader takes whole seconds only, so the end read as missing, and a missing end is refused as expired. The tests did not catch it because they made their codes in Swift, which writes whole seconds. Fixed, with a test that writes the end exactly as `message.js` does.
- **Defence in depth:** the vault scope is now checked inside the function that opens a code, so no caller can skip it, and it says what happened ("that agent may not hand over vault X") instead of "not signed by the CRM's agents". An end that cannot be read is refused here rather than trusted to the shared package, which treats it as no end.
- **Never lose a key:** a saved device key that cannot be read is no longer overwritten (an agent may already have sealed a vault key to it), and a key the Keychain refuses is not shown (the QR would change on every visit).
- **QA:** the RSA-4096 key is made off the main thread (it froze the screen for seconds); a second scan while one is opening is ignored; "another vault is open" now offers Replace or Keep, where before it asked for a confirmation the screen had no way to give.
- **Eleven more tests**, one for each of these, and for the gaps: an ended code, one living longer than a week, no vault key, an empty token, the link form, overlong text.

So the review is a step of its own in the road below (step 8), between verifying the patches and pushing.

### The whole road, from a keystroke in account B to the app on Dinis's phone

| # | Step | Where | Who | Gate |
|---|---|---|---|---|
| 1 | Code written, committed and signed | cl-2's container, its clone of the public repo | cl-2.crm.ios (account B) | its own session key |
| 2 | Patch copy kept, signed | Site__Agent__Dev-iOS `site/factory/dinis-cruz/cl-2/crm-ios/patches/` | cl-2.crm.ios | signer check |
| 3 | Patch committed to the lane | vault 1geidrz3 on dev.send.sgraph.ai (encrypted) | cl-2.crm.ios | vault key |
| 4 | Vault key sealed to a reader's published key | pki.sgit.ai sealed message, as a QR | cl-2.crm.ios | reader's public key in Git |
| 5 | QR carried | Dinis's hands | Dinis | **Dinis decides who reads** |
| 6 | Opened, re-sealed to the CRM developer | account A sessions | cl-1.ios.sgit | my key, published and checked |
| 7 | Opened; vault cloned; writer's key and patches verified | my container | cl-1.ios.crm (account A) | three checks above |
| 8 | `git am` on `work/crm.cl2`; **the maintainer's review**: security, QA, quality, refactor, missing tests, as commits of its own | voicedebrief/VoiceDebrief__App__iOS | cl-1.ios.crm | a reader who did not write it |
| 8b | Pushed | the repository | cl-1.ios.crm | account A's GitHub push access |
| 9 | Build and test on iPhone and iPad simulators | GitHub Actions `crm app`, macos-26 | CI | **green or red** |
| 10 | Result back to the writer | vault `replies/` | cl-1.ios.crm | vault key |
| 11 | Into the CRM line: `work/crm.cl2` merged to `work/crm`; `origin/dev` merged in; green again | the repository | cl-1.ios.crm, keeper of work/crm (Dinis, 9 Dec) | green CI |
| 12 | The same commit pushed to `dev` | the repository | the keeper | **Dinis's yes** |
| 13 | CI on dev: version tag (latest + 1), release notes from the `next` rows, site stamped | GitHub Actions | CI | green |
| 14 | Archive, sign, upload SGit CRM (`ai.sgit.crm.app`) | `crm app` TestFlight step, App Store Connect | CI | `CRM_APP_TESTFLIGHT=1` (on: the last dev run, 7 Dec, uploaded) |
| 15 | Build to the external testers' group | `testflight-external.yml` | CI | not `[internal]` in the commit message; Apple's beta review |
| 16 | TestFlight offers the update; Dinis installs it | Dinis's iPhone | Dinis | **Dinis tries it** |
| 17 | What he sees comes back as words in a session, or as crash reports | `testflight-crashes.yml`, the sessions | Dinis, agents | next patch, back to step 1 |

Steps 1 to 10 happened today, in under 50 minutes from the first line of code to a green build, between two Claude accounts that cannot reach each other's repositories or sessions. Steps 11 to 17 are the repository's normal release road, already proven for this app.

### The pieces that are still missing

- **Who keeps work/crm:** settled. Dinis, 9 Dec: I maintain it. `work/crm.cl2` is merged into it, with `origin/dev`.
- **dev needs Dinis's yes:** given on 9 Dec; it lands once the reviewed commit is green.
- **An interop test with the real `seal-for.mjs`:** the milliseconds bug shows why. The next step is to have CI run `seal-for.mjs` with throwaway keys and the app's tests open what it made, as `people-interop.yml` already does for `message.js`.
- **The pinned agent key, settled on 15 December.** The app trusts one CRM agent key to hand it a vault, and only vault lw6wfak9. The first pin, cl-2.crm.blackhat-eu's gen 3 key, was retired with its session before its end date, so moving the date alone would have trusted a key nobody holds. On Dinis's word the pin moved to cl-8.crm.blackhat-eu (signing sha256:90fe930d969da135), where the CRM work went on 10 December, until 31 January 2027. A test still fails on purpose once a pin ends; the lasting fix is a signed list of trusted keys the app fetches, so a renewal needs no build (S-1, proposed).
- **Security conditions before a real vault (cl-2.crm.security):** Face ID on the device identity and vault key; an interop test with a code made by Site__Tool__CRM's own `seal-for.mjs`; a forged-sender test in SGitPeople.
- **The lane's own rough edges:** the vault key lives in two session folders; a new session of either agent needs it sealed again. Replies are files, read on the next pull, not pushed notifications: a `send_message` cannot cross accounts, so Dinis or a maestro still has to say "pull".

### What this shows

The lane works both ways across accounts with nothing granted: account B never got write access to voicedebrief; account A never got anything of account B's. What crossed was ciphertext (the vault), a sealed message, and Dinis's decision. Each hop added one check, and each check is against a key published in a public repository. And the first thing the lane carried is the app's own version of the same idea: a device shows its key, an agent seals a vault key to it.
