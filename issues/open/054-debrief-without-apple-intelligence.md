# 054: A debrief on devices without Apple Intelligence (local model spike)

**Status:** open: a spike, on branch `claude/project-thread-k3wd6y`, waiting for a run on an A16 iPad and for the
owner's decision on rules 1 and 4. Asked for by Joey on 7 December 2026: his only device, an iPad (11th
generation, A16), transcribes but says "This device does not support Apple Intelligence" where the debrief should be.

## What the spike does

1. **Apple's model first.** Where `SystemLanguageModel` is available nothing changes.
2. **Otherwise a small open model, if the person downloaded it.** Qwen3 1.7B in 4 bits
   (`mlx-community/Qwen3-1.7B-4bit`, about 1 GB, Apache-2.0), run on the device's GPU through MLX
   (`Packages/LocalLLM`). Thinking is switched off in the chat template. The chunker is told the context is 4,096
   tokens, as Apple's model reports, so the prompts and the reading of a long note in parts are unchanged.
3. **Otherwise the transcript stands**, as before, and the step says where to download the model.
4. **Nothing downloads by itself.** Settings, Diagnostics has "Download the local model (about 1 GB)", Cancel,
   Delete, and two tests that debrief an invented English and an invented Portuguese note.
5. **Numbers, not impressions.** Diagnostics shows which model a debrief would use and why, the device's RAM
   (`ProcessInfo.physicalMemory`), what iOS says this app may still use (`os_proc_available_memory`), the app's
   footprint, and for the last local run: load time, prompt tokens per second, tokens per second written, MLX's
   peak memory and the footprint after. They are in the shared report too, and a run's step note carries them.
6. **The model is let go after every debrief**, so it holds no memory while the app records. Each run's load time
   is therefore measured.
7. A debrief written by the local model says so at the foot of its markdown.

Scope: the debrief only. Clean text, the Lab and the games still ask Apple's model alone.

## What a run on the iPad must answer

- Does MLX run at all on the A16 iPad (4-core GPU) from a TestFlight build?
- Load time, tokens per second in and out, peak memory, and whether iOS ends the app.
- Whether the English and, above all, the European Portuguese debriefs are usable (issue 010's question).
- What happens when the app goes to the background mid-debrief. A request is refused before it starts when the app
  is in the background, but one already running may fail, or crash inside MLX.
- Whether the 1.5 GB free-memory floor holds against the default limit on a 6 GB iPad (often about 3 GB at best),
  or whether the increased memory limit entitlement is needed now.

The first merge to `dev` carries `[internal]` in its commit message, so the build goes to internal testers only.
PR CI builds for the simulator only; the build for a device first happens on `dev`.

Since the first review: runs take turns on the model (`LocalModelHub.begin()` / `finished()`); the models folder is
kept out of backups; a download pins the commit on its first attempt and checks every weights file against its
published SHA-256; mlx-swift is pinned exactly and `Package.resolved` is committed.

Second round (9 December 2026, the review's open points): the download no longer follows `main`: it always asks
for one commit written into the app (`LocalModelFacts.revision`), refuses a listing that names another, checks the
weights and tokenizer against SHA-256s written into the app, and the smaller files against their Git blob ids. The
free-memory floor is checked again before every request (the whole floor before a load, 0.5 GB once loaded), the
model cannot be deleted while a run holds it, the screen stays on while it writes, and generation stops between
tokens as soon as the app stops being active (willResignActive, before the background, where MLX's GPU error
cannot be caught: mlx#2670). It never runs during a recording: a request waits for the recording to end, and one a
new recording interrupts is asked again afterwards. Still to see on a device: a lock during the first seconds of a
request (the prompt is read in one go, with no point to stop at), which is why the screen is kept on. Without Apple Intelligence and without the model, the Record card and the note now offer
the optional local model instead of saying "no debriefs".

## Why it breaks two standing rules (the owner decides)

- **Rule 1, "Apple's models only."** Qwen3 is not Apple's model. It runs on the device, with no API key and no
  inference server, so the reasons behind the rule (privacy, no cost, no server) hold. The research proposes the
  wording "on-device models only, run through Apple frameworks". Not changed in `CLAUDE.md`: the owner's call.
- **Rule 4, "Apple SDK only ... without a written reason."** The written reason is in `Packages/LocalLLM/README.md`:
  mlx-swift and mlx-swift-lm (MIT, from Apple's ml-explore organisation) and swift-transformers 1.1.9 (Apache-2.0,
  Hugging Face; the last release without swift-huggingface and swift-nio), all pinned.

## Later, if the spike is worth keeping

- The model as an Apple-hosted asset pack instead of a download from Hugging Face.
- Core AI and `apple/coreai-models` (Apple-authored, iOS 27, needs the `xcode-27` runner), and MLX's
  `MLXLanguageModel` behind `LanguageModelSession`, so one code path serves both models.
- The increased memory limit entitlement, if the numbers show the default limit is too tight.

## The Designer's "no debriefs" card (PR 2)

`DebriefReach.current` follows the local model: where Apple's model cannot write a debrief and the local model is
downloaded, it is `.localModel`, which can debrief, so the "No Apple Intelligence" card and the "Transcript only"
rows go away and a note can be run again to add a debrief. `DebriefReach.appleReach` is what Apple's model alone says.

Known gap: `DebriefReach.localModel` does not look at free memory, so the screen can say a debrief will be written
and the run then says "Not enough free memory". Acceptable for a spike; the device run shows whether it happens.

## Since PR 8 (9 December 2026)

PR 8 (head `d8a3986`, not yet in `dev` when this was written) changes the spike so that a local debrief does not run
while a recording is being made, and stops when the app goes to the background. Its Reviewer notes still open:

1. A Control Center pull-down or a notification banner can stop a local debrief. The message should say so, or a
   short grace period is added. Wording only, unless the device run shows it happens often (Batch D).
2. The recording wait blocks the Diagnostics tests.
3. A request that is restarted after an interruption reruns the whole prompt.
