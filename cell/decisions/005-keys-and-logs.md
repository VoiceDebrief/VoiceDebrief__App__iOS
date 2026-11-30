# 005: keys, tokens and logs on the device (b.security, 30 November 2026, design review)

From b.security's answers (via cl-1.maestro, 23:07 UTC). Design only; no code was reviewed.

1. Tokens in the Keychain, `WhenUnlockedThisDeviceOnly`, not synchronised; sealing them in a vault on the same device adds nothing. Never in files, UserDefaults, logs or backups. The GitHub user token may go without `.userPresence`.
2. AWS look-role credentials: memory only is preferred; the Keychain behind `.biometryCurrentSet` is an acceptable fallback. The app starts with memory only (security.aws.a allowed the fallback; b.security prefers memory).
3. GitHub App: device flow only, expiring user tokens, least permissions, webhooks off, installed on selected repositories (not all) in voicedebrief and SovereignWebsite. "Any account" is acceptable; personal account or organisation is Dinis's call (ownership, not security).
4. Logs: redact by field name, never by value pattern. Authorization logged as the scheme only ("Bearer [redacted]"). No request or response bodies of STS or OAuth calls are ever logged: status, request id and duration only. Always strip AccessKeyId, SecretAccessKey, SessionToken, WebIdentityToken, access_token, refresh_token, id_token, code, code_verifier, and the URL parameters X-Amz-Security-Token, X-Amz-Signature, X-Amz-Credential. Account ids and role ARNs stay out of anything that leaves the device. `os_log` with `.private` for dynamic values; exports pass the same redaction.

**Open, for Dinis:** the Google refresh token. security.aws.a: none, sign in each session. b.security: acceptable in the Keychain with `.userPresence`. The cell recommends none (the stricter one) until sign-in friction is known from use.

**Follow-up for the code:** `Redact.swift` today also matches token-shaped values; it becomes field-name based with the list above, value patterns kept only as a second net.
