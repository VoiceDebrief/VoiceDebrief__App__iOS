# Chronicle

## 30 November 2026

- About 17:55 UTC: cl-1.maestro started cl-1.ios.sgit at Dinis's word, to set up a cell for the SGit iOS app with OAuth access to GitHub and AWS.
- First pass: read the app, the seven `work/sgit-app*` branches and CI. Six branches landed; the share extension branch did not. Found that `sgit-app.yml` builds only `work/sgit-app*`, so the cell's code branches use that prefix.
- Wrote the specs: GitHub App with the device flow (no client secret anywhere); AWS through Identity Center device authorisation into a role wallet, 900 s sessions named `plan-<id>-s<step>`, pending the platform's agreement.
- 18:10 UTC: the cell repository SovereignWebsite/AgileCell__App__SGit-iOS exists (cl-1.maestro). Push access granted to this session; the repository's signing setup (`tools/setup-signing.sh`) was refused by this session's permission check, so nothing is pushed there until Dinis allows it. a.factory's drafts folded into both specs: who owns the GitHub App across two organisations, the callback for a web flow, a Cognito option, the three AWS decisions.
- 18:20 UTC: AWS spec revision 2. a.conductor.aws: Identity Center does not fit; use the site's roles by Google web identity (option A'). security.aws.a's preliminary conditions folded in. auth.ios.sgit started by cl-1.maestro (session_018yvwtP8FPTaEFCiYCEt3A9).
- 18:15 UTC: security.aws.a agreed revision 2 with three conditions (aud one role at a time; a nonce checked in the ID token; behaviours bundled at build with the app's own floor) and answers: look-role credentials may be kept for their hour behind biometry; no Google refresh token.
- 18:30 UTC: Dinis sent two screenshots of the home screen from his iPhone: four real shared vaults on the device, all sections rendering. Notes in device-check-2026-11-30.md.
- 18:37 UTC: second device look, 0.1.147 (164): a 1.30 GB shared vault browsed natively, a photo grid, two vault apps in the web Vault. Four rows of the reality file moved to built.
- 18:48 UTC: Dinis moved AWS IAM administration to his own console login; v3.1 on hold while the catalogue is revised. Role names and the aud list wait for the new commit from a.conductor.aws.
- 19:58 UTC: work/sgit-app-aws-sigv4 green at b0751a3 (all three workflows); its rows kept in cell/landing/aws-sigv4.md until Dinis says to land it.
- 20:24 UTC: work/sgit-app-github-auth green at d2b4755; rows in cell/landing/github-auth.md. auth.ios.sgit moves to X1 (the Sign-ins screen against a stand-in).
- 21:00 UTC: work/sgit-app-signins green at 684191b (contains both auth branches); screens dispatched; rows in cell/landing/signins.md.
- 22:44 UTC: signins at 1f571e9 green with the GitHub request builders and a home picture showing the Sign-ins row (screens run 46529839142). The cell stops adding scope until Dinis lands or redirects.
- 23:07 UTC: b.security's design answers in decision 005. One open point for Dinis: the Google refresh token (none, recommended, or Keychain with .userPresence).
- 7 Dec: Dinis asked whether a release was done: no, waiting on his yes. Gen 1 past recycle (744k); restart.md written; agent site requested.
- 7 Dec: Dinis added a feature: send and receive files through the revised send.sgit.ai, still using dev.vault.sgraph.ai (backlog F1).
- 7 Dec 13:28 UTC: Dinis said "yes, release it". work/sgit-app-signins (a6be42f, rows from cell/landing/signins.md and a `next` versions row) pushed to dev; CI tagged v0.1.149; external TestFlight.
- 7 Dec 14:32 UTC: SGit Vaults 0.1.149 (180) uploaded, added to the external group and submitted for Beta App Review. The first Mac job was cancelled after 37 minutes in the queue (runner 0, issue 127); the re-run passed.
