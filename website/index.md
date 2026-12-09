# VoiceDebrief for iPhone and iPad

A voice note in, a transcript and a short debrief out, on the device. The app is being built to do VoiceDebrief's one job with **Apple's own models and nothing else**: no OpenRouter, no API key, no inference server. What it produces is kept in an **encrypted vault the user owns**, opened with a **passkey**, and signed with the user's own key.

> **Public beta on TestFlight, still in development.** Anyone with the TestFlight link can install the beta. It records or opens a voice note, transcribes it on the device and, where Apple Intelligence is available, writes a debrief there too. It keeps notes on the device and can save one to a vault. It has no account. The results are still being judged on real notes, and parts of it change from build to build. [What is built](built/index.md) is the honest list.

## What it will do

| Step | How | Status |
|---|---|---|
| Bring a voice note | Record in the app or choose a file: in test. Sharing from WhatsApp and its `.opus` files: proposed | [[unverified]] |
| Transcript | Apple's `SpeechAnalyzer`, on the device, with the time of every line | [[unverified]] |
| Debrief | Apple Intelligence, on the device: key points, actions, one sentence. A device without Apple Intelligence (or with it switched off) gets the transcript only, and the app says so | [[unverified]] |
| Keep it | An sgit vault the user owns, encrypted before anything leaves the device. Creating a vault and saving a debrief into it: in test | [[unverified]] |
| Sign in | One passkey, the same account as [pki.sgit.ai](https://pki.sgit.ai), and a recovery code | [[proposed]] |
| One identity | One key bundle (RSA-OAEP 4096 and ECDSA P-256) that signs every debrief | [[proposed]] |

## What exists today

| | | Status |
|---|---|---|
| The app | An iPhone and iPad app, built, tested and delivered to TestFlight by CI | [[built]] |
| The vault engine | `SGitVault`: reads and writes sgit vaults and derives a passkey's door, with tests against published vectors | [[built]] |
| CI | Every push is compiled and tested on a Mac; the vault engine's output is read back by `sgit` | [[built]] |
| This site | Built from markdown, validated, and published from the `dev` branch | [[built]] |

## Where your audio and keys can go

This is every way data can leave the device in the beta today, and whether it happens by default or only when you choose it.

| What | Where it goes | When |
|---|---|---|
| Transcript and debrief | Nowhere. Both are made on the device with Apple's models | Always |
| Apple's speech model | Downloaded from Apple the first time a language is used | Default, on first use |
| A note, a recording or a picture sent to the developer | The beta has a developer inbox built in, so any tester can send to it. A note sent can carry its audio, transcript and debrief; a picture can carry a line of text. Everything is encrypted on the device to the developer's key before it leaves, to an sgit inbox on `dev.send.sgraph.ai`. The recipient list (the person a note is for) starts at "Just me" | Only when you press Send on a note or a picture, or use the Talk to Claude button, which sends its recording to the developer when you stop it (and, if a call or Siri interrupts it, by itself) |
| A vault | Created and kept on the device. A server, such as `dev.send.sgraph.ai`, holds a vault only if you add it as a remote. Files are encrypted on the device first, with keys the server never sees. The server can see the vault's identifier, the size of each encrypted object and when it was written. It cannot see file names, contents or keys. [sgit's security model](https://sgit.ai/security/index.html) states this precisely | Only if you add a server |
| Vault keys, server tokens and your key pair | Kept in the device's Keychain and also in iCloud Keychain, so that Apple can carry them to your other devices. The key that signs this device's commits is never synchronised. The switch is in Vaults, under Keys; turning it off takes everything back onto this device | On by default |
| A local debrief model (about 1 GB) | An optional test for devices without Apple Intelligence. It is downloaded from Hugging Face only when you press Download in Diagnostics, each file is checked against a hash written into the app, and the debrief it writes stays on the device. It has not yet been run on a device | Only when you press Download |

There is no account, no analytics and no OpenRouter or other inference server in the app. The one inbox the beta can send to is the developer's.

What is judged and what is not: notes have been recorded, transcribed and sent from an iPhone and an iPad, and a first debrief has been written on an iPhone. Debriefs on long notes and in Portuguese, the local model and iCloud Keychain syncing between two real devices are untried. [What is built](built/index.md) says so row by row, and this page will change when they do.

## The record

- [How it works](architecture/index.md): the architecture in four drawings, with what is working, what is unconfirmed and what is only decided.
- [Receiving notes](conductors/index.md): how a person or an agent session becomes a recipient, by QR code.
- [What is built](built/index.md): the reality file. If it is not listed there, it does not exist.
- [The plan](plan/index.md): the pipeline, the account, the vault, the identity, milestones and risks.
- [Build and test](develop/index.md): how the repository works and how CI stands in for a Mac.
- [Release history](versions/index.md)
- [Source on GitHub](https://github.com/VoiceDebrief/VoiceDebrief__App__iOS)

Part of [voicedebrief.ai](https://voicedebrief.ai), alongside [MeetScribe](https://meetscribe.chrome-extension.voicedebrief.ai) for Google Meet.
