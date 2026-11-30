# Spec: short-lived AWS credentials in SGit Vaults (proposed, revision 2)

Status: agreed by security.aws.a (revision 2, with three conditions, d8de4b4); proposed to Dinis. 30 November 2026, cl-1.ios.sgit. Nothing here is built. Revision 2 replaces Identity Center with
option A', at a.conductor.aws's answer (18:12 UTC) and security.aws.a's preliminary conditions (work/security.aws.a 14b791d).
Read against `SovereignWebsite/Site__Platform__AWS`: `docs/iam/roles/catalogue.json` (iam.aws.a v3.1, work/iam.aws.a),
`docs/iam/behaviours/README.md` and `behaviours.json` (6be8db6), the escalation catalogue 0.3 (work/security.aws.a 2b3a07f),
and the roles-ui and behaviour-policies briefs (work/conductor.aws.a-2).

> **Hold, 30 November 2026, 18:48 UTC (via cl-1.maestro):** Dinis has moved all AWS IAM administration to his own console
> login. roles-admin and cfn-roles leave the browser, the admin Google tier probably goes, and template v3.1 is on hold
> while iam.aws.a revises the catalogue. The look-roles-only plan below should stand, but no role name, ARN or `aud` list
> is fixed in code until a.conductor.aws gives the revised catalogue's commit. Until then the code takes role ids as data.

## The rules it keeps

- The app uses **the platform's own roles**, `sws-aws-platform-*`, from the catalogue: no second set of rights, no
  permission sets, no role chaining. Every boundary denies `sts:AssumeRole*`, and the app does not need it.
- One step, one role, one session. The app never holds the union.
- Durations by risk level: **look** roles up to 3,600 s; **look-sensitive and change** roles 900 s, one step.
- Every session is named `plan-<id>-s<step>` (for example `plan-7f3a9c-s2`), as in the behaviours README. The name is
  bookkeeping, not a control: CloudTrail also ties calls to a step by access key id.
- Each step sends its demands from `behaviours.json` as the session `Policy`, placeholders filled from the plan. The role's
  boundary is the control; the session policy is defence in depth.
- Read-only first. Until Dinis applies v3 (R-029), the app never uses `sws-aws-platform-change`. Change roles come only
  after the site's plan flow ships.
- **Never on the phone:** `roles-admin` and `cfn-roles`.
- No long-lived AWS keys on the device, no backend of ours, no client secret.

## Option A' (agreed in principle by a.conductor.aws; under review by security.aws.a)

1. **Google sign-in on iOS**: OAuth for installed apps with PKCE in `ASWebAuthenticationSession`, with a **separate iOS
   OAuth client id** (an iOS client has no secret). Scopes `openid` only (plus `email` if the trust needs it); the app
   wants the ID token, not access to any Google API. The pattern is the CRM app's `GoogleAuth.swift`.
2. **`sts:AssumeRoleWithWebIdentity`** with that ID token straight into the step's role: `RoleArn` from the catalogue,
   `RoleSessionName=plan-<id>-s<step>`, `DurationSeconds` by level, `Policy` = the step's demands. This call is unsigned
   (no AWS credentials are needed to make it), so the only thing the device holds before a step is the Google token.
3. The call is made, its result shown, and the credentials dropped (or, for a look role, kept for its hour, see below).

**The one AWS change:** add the iOS client id to the `aud` condition of each **everyday** role's trust policy
**one role at a time, as each is wired**, starting with the look roles `read-billing`, `read-dns`, `read-stacks`;
never all everyday roles at once. iam.aws.a and security.aws.a review each change before Dinis applies it. This is a foundation (console-only) change: Dinis's yes,
security.aws.a's review, applied by iam.aws.a with the other v3.1 foundation items. Never on `roles-admin` or `cfn-roles`.
The `sub` condition stays Dinis's Google subject, unchanged.

## Order of roles

1. `read-billing` (See costs), 2. `read-dns`, 3. `read-stacks`: look roles, which may be kept for their hour. Then
`read-activity` and the other look-sensitive roles (`read-s3-objects`, `read-logs`, `read-lambda`) at 900 s, on a press,
never stored (a.conductor.aws's correction: read-activity is look-sensitive). Change roles not before the plan flow.

## On the device

- **Google tokens**: the ID token in memory only. **No refresh token is kept** (security.aws.a): a fresh sign-in per
  session, one tap in `ASWebAuthenticationSession`. A stolen refresh token would keep minting ID tokens for every role that
  admits the iOS client, and STS cannot revoke what it has issued.
- **Nonce**: each sign-in request carries a random nonce, and the app checks it in the ID token before any use.
- **Look-role credentials**: memory only at first (b.security's preference); where kept, only for a role that the catalogue marks storable AND that is on the app's own keep-list
  (`read-billing`, `read-dns`, `read-stacks`, one constant, security.aws.a's condition 4; it fails closed if the catalogue
  renames them). They may be kept for their hour in the Keychain, this device only, behind biometry
  (`SecAccessControl` with `.biometryCurrentSet`).
- **Look-sensitive and change credentials**: never written anywhere; memory for the step only.
- No credential, token or `Authorization` header is ever shown, logged, put in the activity log or written to a vault.

- **Logs**: decision 005 (field-name redaction; no STS or OAuth bodies; account ids and role ARNs never leave the device).
- **Open for Dinis**: no Google refresh token (security.aws.a, recommended) or one in the Keychain with `.userPresence` (b.security).

## The wallet screen (ux.aws.a's design 12)

Each held role: its catalogue name, what it can do in one line, minutes left, and a Drop button. Look roles green, change
roles amber. No admin role exists on the device. Before each step the screen shows the role, the session name, the
demands and the clock.

## Code

`GoogleIdentity` (sign-in, tokens), `AWSWebIdentity` (`AssumeRoleWithWebIdentity` over `URLSession`, parsing the STS XML),
`AWSRoleWallet` (held roles, expiry, drop), `SigV4` (CryptoKit) and `AWSClient` for the calls. The catalogue and
behaviours are read as published files from the platform's repository at a pinned commit (for development
`work/iam.aws.a` 6be8db6; the release pin comes from a.conductor.aws once v3.1 is on its dev), bundled at build and never fetched or edited by the app. The app keeps its own floor whatever the bundle says: 900 s and
never stored for look-sensitive and change roles.
No AWS SDK.

## Tests

- SigV4 against AWS's published test vectors.
- Recorded STS responses (success, expired token, access denied, invalid identity token), recorded once with the
  credentials replaced; no invented responses.
- Every request: session name matches `^plan-[A-Za-z0-9]+-s[0-9]+$`; duration within the role's cap and its level's
  ceiling; the `Policy` equals the step's demands; no `roles-admin` or `cfn-roles` ARN can be built.
- No credential reaches the activity log; look-sensitive and change credentials never reach the Keychain.

## Options set aside

- **Identity Center** (revision 1's recommendation): a second identity path the catalogue, boundaries and checker cannot
  see; reaching the platform's roles would need duplicate permission sets or widened trust; and turning it on is an
  organisation-level change. Its device-code flow is also a known phishing route.
- **Sign in with Apple** as the web identity: a second identity in every trust policy.
- **Cognito identity pool**: adds a user directory to look after.
- **The AWS sign-in OAuth flow** (`aws login`): its client is AWS's own.

## What Dinis does himself

1. In Google Cloud, in the same project as the site's OAuth client, create an **iOS OAuth client** for the bundle
   `ai.sgit.vaults.app` (https://console.cloud.google.com/apis/credentials). Send the cell the client id; it is not a secret.
2. Say yes to the foundation change, when a.conductor.aws puts it to you with the v3.1 items: the iOS client id added to
   the `aud` of the everyday roles' trust, look roles first.
