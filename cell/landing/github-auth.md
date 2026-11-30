# Ready to land: work/sgit-app-github-auth at d2b4755

Green on 30 November 2026: sgit app run 46492427268, ios run 46492427525 (attempt 3; the first two were cancelled at 15 minutes with no failed step), People interop run 46492427044. Includes the people-clock merge. Waits for Dinis's yes.

## Reality file row, proposed by auth.ios.sgit

| GitHub sign-in groundwork: the device flow without a client secret [[built]] (code and tests); no screen, no client id and no call to GitHub yet [[unverified]] | `Apps/SGit/Sources/Auth`: `DeviceFlow.swift` (RFC 8628 with the network, sleeper and clock passed in: pending, slow_down adding 5 s and never shortening, expired, denied, device flow disabled; GitHub's 200-with-error read as well as RFC 8628's 400; `DeviceToken` never prints itself), `GitHubAuth.swift` (a GitHub App client id entered in Settings, no client secret anywhere; tokens kept in the Keychain this device only and only while unlocked, never synchronised, forgotten on sign-out or expiry, never returned to a view; no refresh until G0 says whether it needs a secret), `Redact.swift` (takes GitHub tokens, AWS key ids, Authorization values and token fields out of text bound for logs); `Engine/SecretStore.swift`: `KeychainStore` gains `whenUnlocked` (default unchanged) | `DeviceFlowTests` and `KeychainHomeTests` on the CI simulator: the state machine, error mapping, form encoding, client id, storage home, expiry, sign-out and redaction, with no response bodies (decision 004); the Keychain accessibility each store asks for (default AfterFirstUnlockThisDeviceOnly, sign-in WhenUnlockedThisDeviceOnly). A real Keychain write of a token is [[unverified]]: the CI build is unsigned, so the simulator Keychain refuses it, and it needs a device check. GitHub's own replies are tested once recorded (G0) |

## Versions next row

| next | (date) | SGit Vaults: the groundwork for signing in to GitHub, not yet on any screen. The app will show a code to enter at github.com and needs no secret of its own; the sign-in is kept only on this device, only while it is unlocked, and is forgotten on sign-out. Nothing talks to GitHub yet. |
