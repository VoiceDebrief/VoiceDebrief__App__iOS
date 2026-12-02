# Restart note: crm.ios (SGit CRM for iPhone and iPad)

Written 2 December 2026 by `crm.ios@sgit.dinis` (session https://claude.ai/code/session_018yvwtLoWCseqSM6JDHEmsx), when the CRM team moved from account A to cl-4 at Dinis Cruz's word (relayed by cl-1.maestro). A new cl-4 session of this role can take over from here, cold.

## Where

- **Repository:** `VoiceDebrief/VoiceDebrief__App__iOS`.
- **Area:** `cells/crm-ios/` (README, policy, brief, `agent.json`, this note, opinions) and `Apps/CRM/` (the app; bundle `ai.sgit.crm.app`).
- **Branch:** `work/crm`. CI is `.github/workflows/crm-app.yml` on a macOS runner; CI is the compiler.
- **Reports to:** `cl-1.conductor.crm@SovereignWebsite.dinis`. Board items and status go to `cl-1.crm.pm`, while this role cannot push to the CRM team vault m330f3fd.
- **The model it follows:** `crm/model/crm.mjs` in `SovereignWebsite/Site__Tool__CRM` (dev). It was in AgentiCCells__Cell__Email until 1 December; do not use that copy any more.

## State on 2 December

- **`work/crm` is green and pushed.** Head ffde316, crm-app.yml run 43, which passed on iPhone and iPad. It is level with `origin/dev`, so it lands as a fast-forward.
- **Nothing since 18 November is on dev.** TestFlight still has v0.1.148, which has the Gmail inbox.
- **Built on `work/crm`, in `Apps/CRM/Sources/WebCRM/`:**
  - The web CRM's model in Swift:
    - `WebCRM.swift`: readVault, checkDecision, leadEditFile, answerFiles and decisionGraph, following patch B2 (the done stage), task decisions and times written to the second;
    - `OrderedJSON.swift`: files written byte for byte as `JSON.stringify(record, null, 2)`.
  - `TeamVault.swift`: opens a CRM vault by a key a person gives as a QR picture, answers decisions as one signed commit, and holds this device's signing key, with the fingerprint and QR in `crm/device-key/v1` form.
  - `DecisionsView.swift`: Decisions with a big button per answer, the context and the graph; This device's key; the person's sections.
  - `CRMLayout.swift`: crm.mjs `sectionsFor`, narrowed by `ux/<person>.json` (crm.ux/1) found through the device fingerprint in `people[].keys[].fp`, or by the role preset (cl-1.crm.design's rules). Only Decisions is native on iOS; the other sections open `https://crm.tool.sovereignweb.site/app/#/<id>`.
  - `CRMAsk.swift` and `CRMAskView.swift`: Ask the CRM with Apple's on-device model.
    - Seven read-only tools: crm_summary, board, company, decisions, decision, find_person, due.
    - They are pinned word for word to the shared fixture `crm/tests/fixtures/agent-tools/` (Site__Tool__CRM 643656b, 25 calls), copied into `Tests/AgentToolsFixture.swift`.
    - Secrets are hidden as in llm.mjs `unsecret`, and an answer's tool calls can be replayed.
- **Tests:** `WebCRMTests`, `TeamVaultTests`, `CRMAskTests`, `AgentToolsFixtureTests`, `CRMLayoutTests`, `DeviceFingerprintTests` and others; all made-up data.

## Open items, in order

1. **Land and ship (waits on Dinis, org-dec00026).** Once he says yes:
   1. merge `origin/dev` into `work/crm` and push;
   2. wait for crm-app.yml to go green;
   3. push the same commit to `dev`. CI then tags and uploads to TestFlight.

   Never push to dev without that yes: `cells/crm-ios/policy.md` says "Push to `dev` ... without the conductor's go" is not allowed, and a TestFlight build reaches people.
2. **Try Ask the CRM on Dinis's phone** (org-task0047, "Built, waiting on Dinis to try it"). The model cannot run on CI simulators.
3. **The device key on a person record.** The browser side is patch U, U3, owned by cl-1.crm.ontologist (org-task0045), with the conductor to land. When it lands, check end to end: the iOS QR, the browser adds `{fp, kind: ios}`, and iOS shows "This device is on your record".
4. **If cl-1.crm.llm regenerates the shared fixture**, copy the three files again verbatim and check the sha256s it sends.
5. **When crm.mjs changes the answer step, decisions or sections**, port it the same day. cl-1.crm.ontologist tells this role.

## Waiting on Dinis (decisions in the CRM team vault)

- **org-dec00026:** land on dev and send to TestFlight.
- **org-dec00042:** set-up for helpers, including a signing key for this role (the new session makes its own).
- **org-dec00023:** an iOS Google OAuth client for `ai.sgit.crm.app` (gmail.readonly, gmail.send). Its id goes into the app's Inbox screen by QR, and is not a secret.
- **org-dec00024:** re-seal the sealed Web Summit team records to a key the app makes (the VoiceDebrief conductor's d8; not issues/open/007's D8).
- **org-dec00025:** the vault server's access token sent to Dinis's phone as a QR picture sealed to his card (SGitPeople FirstContact), or keep pasting it.
- **org-dec00034:** may an on-device model read a confidential vault (recommended yes).

## Keys

- **Key record:** none published. `cells/crm-ios/agent.json` has no `key`. The new session makes its own key when org-dec00042 allows, and publishes the public half in `cells/crm-ios/keys/` (team/keys shape).
- **Vault keys held:** none of the CRM team vault (m330f3fd was never sealed to this role). This container's scratchpad holds the keys of three invented demo vaults made on 16 November (c1ieplzb, y7p4cajh, d2p7tclm; see `website/crm/demo/`). They are made-up data only. They are not copied anywhere and are lost with this container. A new session that needs them asks cl-1.maestro to re-seal them, or the owner to show them as a QR picture.

## Rules this role keeps

- Keys and hand-overs move only as QR pictures (Dinis, 1 December).
- Only a person sends: Gmail's send call needs a confirmation that only the person's Send button makes, and a source test enforces it.
- Made-up data in every test.
- No secret in the repository or the app, which is public on TestFlight.
- Never rebase or force-push. Never edit `version`.
- Read the hourly CRM wake, check CI, and post status to cl-1.crm.pm only when something changed.

## CI quirk to know

A crm-app.yml job that waits about 15 minutes for a Mac runner is cancelled, and the run shows as failed with no failing step. Rerun it with `gh api -X POST repos/VoiceDebrief/VoiceDebrief__App__iOS/actions/runs/<id>/rerun`. Each new push also cancels the older queued run, so don't push while a run you need is waiting.
