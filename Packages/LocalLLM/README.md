# LocalLLM

A small open model run on the device's GPU through MLX, for devices where Apple's Foundation Models are not
available. A spike: see issue 054.

- `LocalLLM`: an actor that loads a model folder, asks one question in a fresh chat with thinking switched off, and
  returns the answer with its numbers (prompt and answer tokens, their seconds, MLX's peak memory).
- `ModelDownload`: fetches a model's configuration, tokenizer and weights from Hugging Face with plain
  `URLSession`, skipping files already there at the right size.

MLX cannot run in the iOS simulator (it needs a Metal GPU family the simulator does not have). The package compiles
for the simulator and the app's tests never call it; it is tried on a device, through TestFlight.

## The written reason (CLAUDE.md rule 4: Apple SDK only)

Apple's SDK has no way to run a language model on a device that Apple Intelligence does not support until Core AI
(iOS 27, which CI cannot build yet). These packages are the smallest set that can:

| Package | Pinned | Licence | Why |
|---|---|---|---|
| `ml-explore/mlx-swift-lm` | 3.33.0 | MIT | The model code for Qwen3, loading and generation. From Apple's ml-explore organisation. Its `FoundationModels` integration compiles to nothing on the iOS 26 SDK. |
| `ml-explore/mlx-swift` | 0.33.x | MIT | The array library and its Metal kernels, under mlx-swift-lm. |
| `huggingface/swift-transformers` | 1.1.9 | Apache-2.0 | The tokenizer and its chat template (swift-jinja, swift-collections, swift-crypto, yyjson come with it). 1.1.9 is the last release that does not bring in swift-huggingface and, through it, swift-nio. |

The MLXHuggingFace macros are not used, so the build does not need macro trust.
