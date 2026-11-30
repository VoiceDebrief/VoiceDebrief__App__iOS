# Ready to land after review: work/sgit-app-signins at 684191b

Green on 30 November 2026: sgit app run 46506802398, ios run 46506802486. Built on github-auth d2b4755 and aws-sigv4 b0751a3, so landing this lands all three. Screens run 46511853069 dispatched for the pictures; cl-1.design reviews them before Dinis is asked.

## Reality file row, proposed by auth.ios.sgit

| Sign-ins [[built]] as a screen; it signs in to nothing yet [[unverified]] | `Apps/SGit/Sources/Auth`: `SignInsView.swift` (GitHub: paste the client id, Sign in, the code, GitHub's device page only, the states, Sign out; AWS: the held roles per design 12 with minutes left and Drop, green look and amber the rest), `SignInsSetup.swift` (a release build shows "Not set up yet"), `SignInsStandIn.swift` (debug builds only, marked on screen), `AWSWallet.swift`; `GitHubAuth` runs the device flow over typed events; the Sign-ins row on the home screen | `SignInsTests` on the CI simulator: the device flow end to end over typed events (approval after a slow-down, refusal, expiry on the app's clock, cancel), that a release build never shows the stand-in, that only github.com/login/device is opened, the wallet (order, expiry, forbidden roles never listed, minutes, Drop). Pictures: signins, signins-signedin, signins-notsetup. The release build shows "Not set up yet" by test of its rule, not yet seen on a device |

## Versions next row

| next | (date) | SGit Vaults: a Sign-ins screen beside Gallery and Settings, for what the app will hold for GitHub and AWS. In this version it says "Not set up yet" for both: signing in is being built and nothing is held or sent. |
