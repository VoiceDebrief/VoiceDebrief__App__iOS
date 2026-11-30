# 002: no client secret in the app, for any provider (proposed)

30 November 2026. The app is public on TestFlight and there is no backend of ours. So a sign-in flow that needs a client secret is not used: GitHub through the device flow with a GitHub App, AWS through a run-time registered public client (Identity Center) or a web identity. Tokens are kept in this device's Keychain, ThisDeviceOnly. Awaiting Dinis's yes.
