# Spec: short-lived AWS credentials in SGit Vaults (proposed)

Status: proposed, 30 November 2026, cl-1.ios.sgit. Nothing here is built. **Not yet checked against the platform's
own design**: this cell could not read `SovereignWebsite/Site__Platform__AWS` (the roles-ui and behaviour-policies
specs on `work/conductor.aws.a-2`) from this session. The design below is written to fit what the brief says of it
(small roles, a role wallet, behaviour policies) and goes to a.conductor.aws, iam.aws.a and security.aws.a before any code.

## The rules it must keep

- Small roles; the app never holds the union of them. One action, one role, one session.
- Short sessions: **900 seconds** for change roles (the STS minimum); read roles no longer than they need.
- Every session named `plan-<id>-s<step>` (the plan and the step it serves), so CloudTrail shows which plan step did what.
  `SourceIdentity` set to Dinis's identity so it carries through role chaining and cannot be changed by the session.
- Read-only first. No change role is wired until the read path has run on a device and been reviewed.
- No long-lived AWS keys on the device, ever. No backend of ours.

## Options

### A. IAM Identity Center, device authorisation, then the role wallet (recommended, subject to the platform)

1. The app registers itself as a public client at run time: `sso-oidc:RegisterClient` (no secret is pre-registered; the
   client secret it returns is per-device, short-lived and kept in the Keychain).
2. `StartDeviceAuthorization` with the start URL; the app opens the verification URL in an `ASWebAuthenticationSession`
   sheet; Dinis signs in on AWS's page (with his passkey or MFA); the app polls `CreateToken`.
3. With the access token, `sso:GetRoleCredentials` for **one** permission set, the wallet entry: its only right is
   `sts:AssumeRole` (and `sts:SetSourceIdentity`, `sts:TagSession`) on the platform's small roles.
4. For each action, `sts:AssumeRole` into the one small role it needs, `DurationSeconds=900`,
   `RoleSessionName=plan-<id>-s<step>`, then the call, then the credentials are dropped.

Fits: AWS hosts the sign-in; no secret in the binary; MFA and passkeys come from Identity Center; the wallet entry
holds no rights to resources. Cost: Identity Center must be on in the organisation; the entry permission set's own
session is at least an hour (it can only assume roles, so that is the hour of the wallet, not of a change right).

### B. The AWS sign-in OAuth flow (`aws login`)

The authorisation code flow with PKCE that the AWS CLI uses against `signin.aws.amazon.com` for console sign-in.
Today its client is AWS's own (the CLI); as far as this cell knows, a third-party app cannot register its own client.
To verify with a.conductor.aws; if the platform has "its own OAuth client" in mind, this is the place it would come
from, and the role wallet in A step 4 is unchanged.

### C. Sign in with Apple as a web identity

Each small role trusts Apple's OIDC provider (`appleid.apple.com`, audience `ai.sgit.vaults.app`, subject Dinis's Apple
user id); the app calls `AssumeRoleWithWebIdentity` with a fresh Apple identity token per action, 900 s. No AWS sign-in
at all, Face ID per action. Costs: the identity is an Apple account rather than an AWS one; every role's trust policy
names it; Apple tokens are short and cannot be refreshed without a server, so each action asks for Face ID (which some
will call a feature).

### D. A Cognito identity pool

A Cognito user pool (or another OIDC provider) signs the person in; the identity pool exchanges that for a role through
`AssumeRoleWithWebIdentity`. It adds an AWS-hosted sign-in that is not Identity Center, and a user directory to look
after. Note: "sign in with GitHub" cannot feed AWS directly. GitHub's OIDC tokens are for Actions workflows only, so
GitHub as the identity would need a broker, which is a backend.

## Recommendation

A, with the wallet entry being the platform's role wallet, if a.conductor.aws confirms it fits the roles-ui design; C
held as the fallback that needs no Identity Center. B only if AWS opens client registration.

## How it works in the app

- `AWSAuth` (device authorisation and the Identity Center token, Keychain, `ThisDeviceOnly`), `AWSRoleWallet` (lists the
  small roles from the platform's published list, assumes one per action), `AWSClient` (SigV4 signing with CryptoKit,
  `URLSession`; no AWS SDK).
- The screen shows, before each call, the role, the session name and its 900 s clock. Credentials are never shown,
  logged or written to a vault.
- Read-only actions first: who am I (`sts:GetCallerIdentity`), list the roles the wallet offers, read a bucket listing
  or a CloudTrail lookup under a read role.

## Tests

- SigV4 against AWS's published test vectors (they are real, not invented).
- Recorded responses for `RegisterClient`, `StartDeviceAuthorization`, `CreateToken` (pending, slow down, success,
  expired) and `AssumeRole`, recorded once against a sandbox account with the credentials replaced.
- A test that every `AssumeRole` request carries `DurationSeconds=900` for a change role and a session name matching
  `^plan-[A-Za-z0-9]+-s[0-9]+$`.

## What Dinis does himself

Three decisions, one line each: which AWS account or accounts; which identity source (A, C or D); and the first role,
as exact actions and resources (read-only, nothing account-wide) and its session length.

1. Decide with a.conductor.aws whether the app joins the platform's role wallet (option A) and which account and region.
2. If A: confirm IAM Identity Center is on (https://console.aws.amazon.com/singlesignon), send the cell the AWS access
   portal start URL and region (not secrets), and let iam.aws.a create the wallet entry permission set and the first
   read role. The cell prepares the exact policy JSON for iam.aws.a and security.aws.a to review; no AWS change is made by this cell.
