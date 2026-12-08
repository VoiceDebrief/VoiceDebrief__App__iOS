# Sign in with Google in SGit Vaults (ai.sgit.vaults.app): briefing for the app lead

8 December 2026. Read-only research. Repository paths are in `/home/user/VoiceDebrief__App__iOS` (cell files on `work/sgit-ios-cell`, code on `origin/dev` at 9c1216a). External repositories were shallow cloned into `/home/user/ext/`: `SovereignWebsite/Site__Platform__AWS` at 91aec23 (dev, 8 December 2026) and `SovereignWebsite/Site__Agent__AWS` at 30e5b7f (8 December 2026). No key or token was read or printed. Google OAuth client ids quoted from the platform's `config.js` are public by design (that file says "Neither value is a secret", `site/config.js:1`).

## 1. What the cell has decided and built for Google

### Decided (all proposed, none built)

- **Why Google at all:** Google is the web identity for AWS, not a general sign-in. The platform's `sws-aws-platform-*` roles trust only the owner's Google sign-in, so the app signs in to Google and calls `AssumeRoleWithWebIdentity` directly into the catalogue's roles (`cell/decisions/003-aws-through-the-sites-roles.md:3`; `cell/specs/aws-access.md:29-37`).
- **Client:** a separate **iOS OAuth client id**, which has no secret; PKCE in `ASWebAuthenticationSession`; scope `openid` only (plus `email` if the trust needs it); the app wants the ID token, not any Google API. The CRM's `GoogleAuth.swift` is the pattern to follow (`cell/specs/aws-access.md:31-33`). No client secret for any provider (`cell/decisions/002-no-client-secret.md:3`).
- **Tokens:** the ID token in memory only. Each sign-in carries a random nonce, and the app checks it in the ID token before using the token (`cell/specs/aws-access.md:53-56`; security.aws.a's condition, `cell/chronicle.md:10`).
- **Refresh token: still open.** The spec and security.aws.a say keep none: sign in fresh each session, because a stolen refresh token keeps minting ID tokens for every role that admits the client (`cell/specs/aws-access.md:53-55`). b.security says the Keychain behind `.userPresence` is acceptable (`cell/decisions/005-keys-and-logs.md:10`). The cell recommends none. A decision request is waiting for Dinis (`cell/decision-requests/2026-12-07__google-refresh-token.json:10-11`).
  - **Inconsistency:** backlog item A2 still says "refresh token in Keychain ThisDeviceOnly" (`cell/backlog.json:67-74`). That contradicts the spec, so it needs correcting once Dinis answers.
- **Logs:** redact by field name. Always strip `id_token`, `refresh_token`, `access_token`, `code`, `code_verifier` and `WebIdentityToken`. Never log OAuth or STS bodies (`cell/decisions/005-keys-and-logs.md:8`).
- **Code names in the spec:** `GoogleIdentity` for sign-in and tokens, beside `AWSWebIdentity`, `AWSRoleWallet` and `SigV4`. No AWS SDK (`cell/specs/aws-access.md:75-80`).
- **Hold on the AWS side:** Dinis moved IAM administration to his console. The catalogue (v3.1) is being revised, "the admin Google tier probably goes", and no role name, ARN or `aud` list may be fixed in code until a revised catalogue commit arrives (`cell/specs/aws-access.md:9-12`).

### Built on dev (all of it upstream or downstream of the Google sign-in; the sign-in itself is not built)

- `Apps/SGit/Sources/Auth/AWSWebIdentity.swift`: builds and checks the unsigned STS request. It takes the Google token as `webIdentityToken` (lines 148-156), refuses an empty token (line 305) and sends it as the `WebIdentityToken` form field to `https://sts.<region>.amazonaws.com/` (lines 309-327). The header says the call itself waits for a recorded response (lines 3-5).
- `SigV4.swift`, `AWSWallet.swift`, `GitHubAuth.swift`, `DeviceFlow.swift`, `SignInsView.swift`: GitHub device flow and the AWS wallet. The screen has no Google row: `git grep -i google` over `Apps/SGit/Sources` finds only comments (`AWSWebIdentity.swift:3`, `GitHubAuth.swift:7`).
- `SignInsSetup.swift:7-33`: a release build always returns `.notSetUp`, and only debug builds get the stand-in (`SignInsStandIn.swift:1-88`, which has no Google part).
- `Redact.swift:11-19`: matches `id_token`, `refresh_token`, `access_token` and `SessionToken`, but not `code`, `code_verifier` or `WebIdentityToken` as field names. Decision 005 asks for those and for field-name redaction (`cell/decisions/005-keys-and-logs.md:12`). Not done on dev.
- **The one working Google OAuth in the repository** is the CRM's `Apps/CRM/Sources/Mail/GoogleAuth.swift`, added in b739232 on 17 November 2026:
  - PKCE S256 (lines 74-87)
  - redirect `com.googleusercontent.apps.<id>:/oauth2redirect` (lines 66-70)
  - `ASWebAuthenticationSession` with a state check (lines 107-132)
  - exchange at `oauth2.googleapis.com/token` with no secret (lines 165-185)
  - revoke on sign out (lines 135-149)
  - the client id is pasted or scanned in, with either orientation accepted (lines 55-63)

  It asks for Gmail scopes with `access_type=offline` and `prompt=consent` (lines 29, 99-100), keeps the refresh token (line 181-183), and ignores `id_token`. It has no `openid` and no nonce. The reality file marks it unverified: "Gmail itself not tried: it needs the owner's iOS OAuth client and a device" (`website/built/index.md:90` on dev).

### Still missing

1. Dinis creates the iOS OAuth client for `ai.sgit.vaults.app` and sends its id (`cell/specs/aws-access.md:102-103`; `cell/restart.md:23`; `cell/decision-requests/2026-12-07__github-app-and-google-client.json:10-11`; `cell/now.md:8` lists it as blocking).
2. Dinis's answer on the refresh token (see above).
3. The foundation change: the iOS client id added to the `aud` of the look roles, one role at a time, reviewed by iam.aws.a and security.aws.a (`cell/specs/aws-access.md:39-43, 104-105`). Until then STS will refuse the app's token, whatever the app does.
4. The revised catalogue commit (`cell/specs/aws-access.md:9-12`).
5. The code: `GoogleIdentity`, a Google row on the Sign-ins screen, the missing redaction fields, and a recorded token response for tests (decision 004).

## 2. The other Google sign-in work (SovereignWebsite)

The GitHub code search for `accounts.google.com`, `googleusercontent`, `AssumeRoleWithWebIdentity` and `google` in `org:SovereignWebsite`, `org:SGit-AI` and `org:voicedebrief` returned 0 results each. The session's GitHub token is invalid, and org listing is blocked ("sessions are bound to their configured repositories"), so the zero is not evidence of absence. The work was found by cloning the public repositories named in the cell's specs.

### A. Google sign-in to AWS in the browser (`Site__Platform__AWS`, dev 91aec23)

- **Google Identity Services**, loaded from `https://accounts.google.com/gsi/client` (`site/app.js:140`) and initialised with `client_id: cfg.googleClientId`, `auto_select: true` and `use_fedcm_for_prompt: true` (`site/app.js:142-143`). The page asks Google again a minute before the ID token expires (`site/app.js:128-134`).
- **The STS call:** `AssumeRoleWithWebIdentity` is posted to `https://sts.amazonaws.com/` with `WebIdentityToken: mem.idToken` (`site/app.js:220-223`). Credentials are held in memory, and a restored sign-in is refused for non-storable roles (`site/app.js:190-197`).
- **Clients:** all in Google Cloud project **sovereign-web-platform**, project number prefix `374618197906` (`site/config.js:2-13`).
  - `googleClientId` is the client "aws-platform" (type Web, origin `https://aws.platform.sovereignweb.site`).
  - `signClientId` is the client "aws-platform-sign" (type Web), "No AWS role may ever trust it".
- **Trust policies:**
  - Live bootstrap v2.3b: `Principal: { Federated: accounts.google.com }` with `StringEquals` on `accounts.google.com:aud` = the single `GoogleClientId` parameter and `accounts.google.com:sub` = `GoogleSub` (`site/cloudformation/bootstrap.yaml:12-19, 33-38`).
  - v3 draft foundation: the same, with one `GoogleClientId` for `aud` and the subs `DailySub` and `ChangeSub`, plus a separate `AdminClientId` for the roles-admin page (`site/apply/foundation.json:4-18, 260-280`).
- **No iOS client is mentioned anywhere** in this repository: grep for "iOS client", "iOS OAuth" and `ai.sgit.vaults` finds nothing.
- **A test that would block the iOS `aud` as written:** `test/sign-client-trust.test.mjs:1-27` asserts that every Google client id in `site/apply`, `site/cloudformation` and the twin files equals the platform client. Adding the iOS id to a trust policy means changing that test (allowing a named iOS client) in the same change. The check is right in spirit; it just needs a third allowed client.

### B. "Signing with Google sign-in": probably the "really cool Google signing" Dinis meant

This is a strong guess, not a confirmed match.

- **The verifier:** `Site__Platform__AWS/site/poc/lib/verify-id-token.mjs:1-48` checks a Google ID token in the browser with WebCrypto:
  - RS256 against `https://www.googleapis.com/oauth2/v3/certs` (line 14)
  - the issuer (line 15) and the age, at most 600 s (line 16)
  - `aud` equals the client (line 41)
  - the nonce equals a 64-hex hash (line 45)
- **Flow A:** `site/poc/flow-a/flow-a.js:1-4, 64-78`. An agent commits a statement. Dinis signs in with the **signing client**, with `nonce` set to the statement's SHA-256, and the (statement, ID token) pair is the signature. The page refuses to run if the signing client is missing or equals the platform client (lines 64-65), because "its token opens AWS roles".
- **The plan:** `Site__Agent__AWS/site/factory/dinis-cruz/cl-2/sign/plan.md` (v0.3, 8 December 2026). S1 signs a text, S2 sends between two parties, S3 signs files, S4 covers PDFs and other proposals. Dinis answered on 8 December at about 02:29 UTC: push to the live site, check against Google's current keys, show the email, PDFs first (`.../cl-2/sign/now.md:19`). S1 to S3 are planned under `site/poc/sign/` but are not on Platform dev yet: `site/poc` holds only `flow-a`, `grant` and `lib`.
- **Licence to Execute grant:** STS credentials are sealed in the browser to an agent's published key, in the format of `sgit pki decrypt` (RSA-OAEP plus AES-256-GCM; `site/poc/lib/envelope.mjs:1-25`). The agent's key commit is checked with sshsig (`site/poc/lib/sshsig.mjs:1-3`).
- **Shared library:** there is no packaged library. The shared pieces are the plain ES modules in `site/poc/lib/` and the site's own `sigv4.js` and `transport.js`. None of it is Swift.

### What an iOS app can reuse

- **The same Google Cloud project (sovereign-web-platform).** The cell already asks for this (`cell/specs/aws-access.md:102`). It keeps the consent screen and the owner's account in one place. AWS does not care which project a client belongs to: the trust names client ids.
- **Not the same audience.** An iOS client's ID token carries its own client id. AWS maps `accounts.google.com:aud` to the token's `azp` when present, otherwise `aud` (AWS IAM condition keys, https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_policies_iam-condition-keys.html). So the iOS client id has to be added to `aud` on each role. The web client cannot be reused from the app without its secret, which decision 002 refuses. This is the foundation change in `aws-access.md:39-43`.
- **The same `sub` condition.** Google: `sub` is "unique among all Google Accounts and never reused" (https://developers.google.com/identity/openid-connect/openid-connect). Whether it is identical across clients is not stated there. The platform team also lists this as unconfirmed (`verify-id-token.mjs:12-13`). Confirm it on the first real sign-in by comparing the app's `sub` with the one the site shows (`site/app.js:112`). The cell keeps the sub condition unchanged (`aws-access.md:43`).
- **The logic, ported to Swift:** the token checks in `verify-id-token.mjs` (issuer, aud, exp, age, nonce), the STS form (already ported in `AWSWebIdentity.swift:309-327`), and the rule that a token for the AWS client never leaves the device (flow A's separate signing client).

## 3. The smallest path to a working "Sign in with Google" (Apple SDK only)

### What Google says (fetched 8 December 2026)

- **No secret for iOS clients:** "The `client_secret` is not applicable to requests from clients registered as Android, iOS, or Chrome applications." (https://developers.google.com/identity/protocols/oauth2/native-app)
- **Loopback is out for iOS:** "The loopback IP address redirect option is DEPRECATED for Android, Chrome app and iOS OAuth client types." (same page)
- **The custom scheme, unresolved:**
  - The installed-apps page now describes the Desktop client type and says "For mobile apps, see the Android and iOS authorization guides". It also says, generally, "Custom URI schemes are no longer supported due to the risk of app impersonation", and specifically "no longer supported on Android and Chrome apps" (same page). iOS is not named in that restriction.
  - Google's iOS guide still tells apps to register "a custom URL scheme based on the reversed client ID" (for example `com.googleusercontent.apps.1234567890-abcdefg`), and says the client type "must be configured as iOS" (https://developers.google.com/identity/sign-in/ios/start-integrating). That guide covers only the Google Sign-In SDK, and says nothing on calling the OAuth endpoints directly or on AppAuth.
  - Conclusion: the reversed client id scheme is still Google's iOS mechanism. Calling it without the SDK (as the CRM does) is not documented by Google, and was not seen working on a device (`website/built/index.md:90`).
- **PKCE:** "Always use PKCE (Proof Key for Code Exchange) when requesting authorization codes." (native-app page)
- **ID token needs `openid`:** the `id_token` is "only returned if your request included an identity scope, such as `openid`" (native-app page).
- **Refresh tokens come anyway:** "refresh tokens are always returned for installed applications" (native-app page). If Dinis says "no refresh token", the app has to discard it at once and preferably revoke it, rather than rely on not getting one.
- **Nonce:** listed as "(Required) A random value generated by your app that enables replay protection" in the authentication URI parameters. Validation means checking `iss` is `https://accounts.google.com` or `accounts.google.com`, `aud` is the client id, and `exp` has not passed (https://developers.google.com/identity/openid-connect/openid-connect).

### Steps

1. **Dinis, in Google Cloud Console** (https://console.cloud.google.com/apis/credentials, project sovereign-web-platform):
   - Create OAuth client ID, type **iOS**, bundle ID `ai.sgit.vaults.app`.
   - Leave App Store ID and Team ID optional; their exact form fields were not verified from Google's pages this session.
   - Send the client id. It is not a secret. Do not create a secret; an iOS client has none.
   - The consent screen already exists for the web clients. `openid` is a basic scope, so no new verification is expected. That last point is not verified from Google's pages this session.
2. **App, `Apps/SGit/Sources/Auth/GoogleIdentity.swift`**, adapted from `Apps/CRM/Sources/Mail/GoogleAuth.swift`:
   - **Reuse:** PKCE, the reversed-scheme redirect, the `ASWebAuthenticationSession` wrapper, the state check and the form encoding.
   - **Change:**
     - set `scope=openid` and add `nonce=<random>`
     - drop `access_type=offline` and `prompt=consent`
     - read `id_token` from the token response and decode its payload
     - check `iss`, `aud`, `exp` and the nonce before any use (the signature is checked by STS when the token is used)
     - keep the token in memory only
     - discard any `refresh_token`, or follow Dinis's answer
   - **Client id:** pasted in on Sign-ins, as for GitHub (`GitHubAuth.swift:77-90`). Nothing is built in.
   - **Info.plist:** none of the repository's apps registers `CFBundleURLTypes` (`git grep` finds none). The CRM relies on `ASWebAuthenticationSession(url:callbackURLScheme:)` catching the redirect itself. Not verified against Apple's page this session, because the page did not render.
3. **The Sign-ins screen:** a Google row showing signed in or not and the minutes left on the ID token, never the token itself. `SignInsSetup` must stop forcing `.notSetUp` for the Google row only once it works (`SignInsSetup.swift:26-33`). The status-screen test in `CLAUDE.md` applies.
4. **Redaction:** add `code`, `code_verifier` and `WebIdentityToken` as field names in `Redact.swift:11-19` (decision 005).
5. **Tests:** the authorise URL (scope `openid`, nonce, S256, no `access_type`), PKCE against RFC 7636 (the CRM already has this), the nonce, aud, iss and exp checks, and that no token reaches the activity log. Token-response parsing waits for one real response, recorded once with the values replaced (decision 004).
6. **First milestone** (no AWS change needed): sign in on a device, show the `sub` and confirm it matches the site's. **Second milestone:** after the `aud` change on `read-billing`, wire `GoogleIdentity` into `AWSStepSession.webIdentityToken` (backlog A3, `cell/backlog.json:76-84`).

### Risks

- **Google could stop supporting custom schemes for iOS.** It already has for Android and Chrome apps (native-app page). The fallback is the Google Sign-In SDK, a third-party Swift package that `CLAUDE.md` rule 4 forbids without a written reason, or a universal-link redirect, which Google does not document for iOS clients.
- **The `aud` change widens trust.** Every role that lists the iOS client will accept any ID token minted for it for Dinis's `sub`. Hence one role at a time, and never `roles-admin` or `cfn-roles` (`aws-access.md:39-43`). The platform test `test/sign-client-trust.test.mjs` has to be amended in the same change, or it will fail.
- **A leaked ID token works until it expires.** It is a bearer token for STS in every role admitting the client, about an hour by Google's token lifetime (not checked this session). So no logging, no export, and never reuse the AWS client's token as a signature (flow A's rule, `flow-a.js:64-65`).
- **The refresh token arrives regardless,** so "none" has to be enforced in code.
- **The AWS side is on hold** (`aws-access.md:9-12`): role names, ARNs and the `aud` list may change, which is why the code takes role ids as data.
- **Bundle id spoofing.** A custom scheme can in principle be claimed by another app. This is mitigated by PKCE, since the verifier never leaves the app, and by the state and nonce checks.

## 4. Ties to a device key or PKI identity

- **In the cell's Google and AWS specs: not found.** The Google token is used only as a web identity for STS. The cell's only device-key mention is GitHub tokens "sealed to the device key in an sgit vault" as an alternative to the Keychain (`cell/specs/github-sign-in.md:14-16`). b.security later said that sealing on the same device "adds nothing" (`cell/decisions/005-keys-and-logs.md:5`).
- **The app's own identity:** `PeopleModel` makes the person's key pair, RSA 4096 to receive and P-256 to sign, kept in iCloud Keychain, only when asked on the You screen (`Apps/SGit/Sources/People/PeopleModel.swift:6-8, 60, 259-262` on dev). The repository's design is "the passkey is a lock, not an identity" (`.claude/CLAUDE.md`, decision 3). On the same reading, Google is a lock for AWS roles, not the app's identity.
- **The bridge exists only as a proposal in the signing plan:** S4e, "A long-lived key bound once to Google". The device makes a non-exportable key pair, and "Google signs its public key once (nonce = its hash)". After that the device key signs each item, "the natural bridge to the Licence to Execute and to Dinis's published key" (`Site__Agent__AWS/site/factory/dinis-cruz/cl-2/sign/plan.md`, section 4, S4e). On iOS this would mean one Google sign-in with `nonce = SHA-256(the P-256 signing public key)`, through a **separate signing client** (not the one in any AWS `aud`, as flow A requires). It is proposed by cl-2.aws.sign, not picked by Dinis and not built anywhere.
- **The Licence to Execute grant** shows the other direction: credentials sealed to an agent's sgit PKI key in `sgit pki decrypt` format (`Site__Platform__AWS/site/poc/lib/envelope.mjs:1-4`). Whether the iOS RSA-4096 receive key can open that envelope format was not checked.
