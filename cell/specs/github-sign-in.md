# Spec: signing in to GitHub from SGit Vaults (proposed)

Status: proposed, 30 November 2026, cl-1.ios.sgit. Nothing here is built.

## What it is for

Dinis acts on his repositories from the iPhone and iPad: read files, issues and pull requests, then (later steps)
comment, open an issue, push a file into a vault-backed repository. Every call names the repository it touches.

## Constraints

- The app is public (TestFlight external): nothing in the app binary may be a secret. So **no client secret** in the app.
- No backend of ours. So no token-exchange server holding a secret.
- Tokens live only in this device's Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, not synchronised), or
  sealed to the device key in an sgit vault. Never in a repository, a log, the activity log, a crash report or a vault
  in clear.
- Apple SDK only: `AuthenticationServices`, `URLSession`, `Security`. No GitHub SDK.

## Option 1: kind of app

| | GitHub App (recommended) | OAuth App |
|---|---|---|
| What it can touch | Only the repositories Dinis installs it on, and only the permissions picked (fine-grained: Contents, Issues, Pull requests, each read or write) | Every repository the user can reach; scopes are coarse (`repo` means all private repositories, read and write) |
| Token life | User access token expires after 8 hours; refresh token lasts 6 months | Does not expire unless revoked |
| Acts as | Dinis, limited to the intersection of his rights and the app's permissions | Dinis, with the whole scope |
| Device flow | Supported (opt in per app) | Supported |

The GitHub App is the small-roles model on GitHub's side: per repository, per permission, short tokens.

## Option 2: the flow

| | Device flow (recommended) | Authorisation code with PKCE in `ASWebAuthenticationSession` |
|---|---|---|
| Needs a client secret? | **No**: `client_id` only | **Yes**: GitHub's code exchange still requires `client_secret`, with or without PKCE (to verify again before step G1; if GitHub has dropped the requirement for public clients, this becomes the better user experience) |
| User experience | The app shows an eight-character code and opens `github.com/login/device` in an `ASWebAuthenticationSession` sheet; Dinis enters the code and approves; the app polls `login/oauth/access_token` | One sheet, one approval, back in the app by a URL scheme |
| Fits "no backend, no secret" | Yes | Only with a secret in the binary (refused) or a server (refused) |

If the authorisation code flow is ever chosen, its callback is a scheme owned by the app,
`ai.sgit.vaults.app://oauth/callback` (or a universal link on a domain the app owns), and the exchange without a client
secret has to be confirmed first; a server-side exchange would break "no backend of ours" and is Dinis's call.

The refresh of an expired user token may also need the client secret for a GitHub App (to verify in step G1). If it
does, the app does not refresh: after 8 hours it runs the device flow again. That is acceptable for an owner-only tool
and keeps the token window at 8 hours.

## Permissions, kept minimal

Step by step, never more than the step needs:

1. G1 read-only: **Metadata: read** (always granted), **Contents: read**. Installed on selected repositories only.
2. G3: add **Issues: read**, **Pull requests: read**.
3. G4 (writes, each confirmed in the app before the call): **Issues: write** or **Contents: write**, added only when that
   step lands, and only on the repositories named in the plan.

No account or organisation permissions. No webhooks (the app has no server to receive them).

## How it works in the app

- A `GitHubAuth` type beside `Engine/SecretStore.swift`, shaped like the CRM's `GoogleAuth`: the client id is entered
  in Settings (pasted or scanned); it is not a secret, but entering it keeps the binary free of any account's details.
- `POST https://github.com/login/device/code` (client_id), show `user_code`, open `verification_uri`; poll
  `POST https://github.com/login/oauth/access_token` with `grant_type=urn:ietf:params:oauth:grant-type:device_code`
  at the `interval` GitHub gives, backing off on `slow_down`.
- Tokens go straight into the Keychain; the type never returns them to a view, never logs them, and redacts any
  `Authorization` header in the activity log.
- A `GitHubClient` makes REST calls (`api.github.com`, `X-GitHub-Api-Version` pinned), each naming the repository; the
  app shows which repositories the installation allows (`GET /user/installations/{id}/repositories`).
- Sign out deletes the Keychain items and links to the app's page on GitHub to revoke it.

Security review (b.security, decision 005): device flow only, expiring tokens, webhooks off, installed on selected repositories only; the token in the Keychain without `.userPresence` is acceptable; logs follow decision 005.

## Tests

- Unit tests replay recorded GitHub responses (device code, `authorization_pending`, `slow_down`, success, `expired_token`,
  `access_denied`), recorded once by hand with a throwaway app and the codes and tokens replaced: no invented responses.
- A test that the Keychain item is written `ThisDeviceOnly` and that no token string reaches the activity log.
- A test that the binary's resources contain no `client_secret` field (beside `website/admin/validate.mjs`).

## What Dinis does himself

1. Create the GitHub App: https://github.com/settings/apps/new
   - Name: e.g. `SGit Vaults (Dinis)`. Homepage: https://ios.app.voicedebrief.ai
   - Callback URL: none needed. **Enable Device Flow: on.** Expire user authorisation tokens: on.
   - Webhook: **off**. Permissions: Repository → Metadata read, Contents read. Nothing else for now.
   - Who owns it and where it can be installed: the repositories sit in more than one organisation
     (`voicedebrief`, `SovereignWebsite`). An app that is "only on this account" can be installed only where it is
     owned. So either make it under one organisation's Settings, Developer settings, GitHub Apps (an organisation owner
     does this) and use it for that organisation's repositories only, or own it on your personal account with "Any
     account" and install it on each organisation yourself. Being installable elsewhere gives nobody anything: each
     installation is approved by that account's owner, and the device flow signs in only you. Recommended: the second,
     one app for all your repositories.
   - **Do not generate a client secret** (it is not needed for the device flow). Do not generate a private key.
2. Install it on the repositories you want (Install App → Only select repositories).
3. Send the cell the **Client ID** (starts `Iv`; it is not a secret). Nothing else.
