# Scribe

A menu bar Mac app for local dictation. Hold **Right Option**, speak, let go, and the cleaned-up text is pasted at your cursor. Speech recognition (whisper.cpp) and cleanup (a small MLX LLM) both run on your Mac. The only network use is downloading models.

## Requirements

- Apple silicon Mac, macOS 26 or later
- Xcode 27 or later, plus CMake (`brew install cmake`)
- Xcode's Metal Toolchain: `xcodebuild -downloadComponent MetalToolchain` (MLX needs it)

## Build and run

```sh
scripts/build_whisper.sh        # ~20 s: builds Frameworks/whisper.xcframework (macOS only, static)
open scribe.xcodeproj           # then Run (⌘R)
```

On first build, Xcode resolves the Swift packages (mlx-swift-lm, swift-huggingface, swift-transformers).

From the command line:

```sh
xcodebuild -project scribe.xcodeproj -scheme scribe -configuration Release -derivedDataPath .build/dd build
open .build/dd/Build/Products/Release/scribe.app
```

Use a **Release** build for real use: MLX's C++ code is unoptimized in Debug builds, which makes cleanup about 1.6× slower.

### Signing

The project signs with "Sign to Run Locally" because no signing identity was set up. macOS remembers permissions per signature, so ad-hoc signed rebuilds may ask for permissions again. To avoid that, pick your Personal Team under *Signing & Capabilities* (this sets a stable Apple Development identity).

## Permissions

Scribe asks for three permissions. Settings → General shows each one's status with a button that opens the right System Settings pane.

| Permission | Why |
| --- | --- |
| Microphone | Records while you hold the key |
| Input Monitoring | Notices the dictation key in any app |
| Accessibility | Pastes with a synthetic ⌘V |

Without Accessibility the text is left on the clipboard and the overlay says "Copied". In password fields (secure input) Scribe never pastes; it copies and tells you.

## First run

1. Open the menu bar icon → **Settings…** → **Models**.
2. Select **Small (English)** (speech) and **Qwen3 1.7B** (cleanup). Selecting a model downloads it.
3. Grant the permissions in **General**, then hold Right Option in any text field and speak.

Models live in `~/Library/Application Support/Scribe/Models/`. Usage counters (never any text) live in `~/Library/Application Support/Scribe/stats.json`.

## How it works

```
hold key → AudioCapture (16 kHz mono) → LiveTranscriber (partial text in the glass pill)
release  → WhisperEngine final pass → MLXTextCleaner (4 s limit, validated) → TextInserter (paste, restore clipboard)
```

`App/AppCoordinator.swift` runs the session as a small state machine; every other piece is behind a protocol (`SpeechRecognizer`, `TextCleaner`, `TextInserting`, `AudioSource`) so it can be swapped or faked in tests.

| Folder | What's there |
| --- | --- |
| `App/` | `AppCoordinator` (session flow), `SessionState` |
| `Input/` | `HotkeyMonitor` (event tap for the modifier key) |
| `Audio/` | `AudioCapture`, `RingBuffer` |
| `Speech/` | `WhisperEngine`, `LiveTranscriber`, transcript filter |
| `Cleanup/` | `MLXTextCleaner`, `CleanupPrompt` (prompt + validation), `CleanupEval` |
| `Output/` | `TextInserter` |
| `Models/` | `catalog.json` (edit to change the model list), `ModelStore`, `FileDownload` |
| `Stats/` | `StatsStore` |
| `Support/` | settings, permissions, power state, logging |
| `UI/` | overlay pill, menu, Settings tabs |

### Choices worth knowing

- **Whisper**: greedy decoding (beam search measured slower with the same text), English, Silero VAD built into whisper.cpp, plus a small energy gate so silence never reaches the model. The final pass covers the whole recording; whisper.cpp itself walks clips longer than 30 s in 30 s windows.
- **Live text** refreshes every 0.7 s on power, 1.2 s on battery, twice as slow when the Mac is hot, and turns off in Low Power Mode (setting: Automatic).
- **Cleanup** uses the model's chat template with thinking turned off, temperature 0, and falls back to the raw text when the output is empty, too long, too short, a refusal, or late.
- **Idle**: nothing runs while idle. The microphone is only on while the key is held, and models unload after 5 idle minutes (configurable).

## Tests and evals

```sh
xcodebuild -project scribe.xcodeproj -scheme scribe -derivedDataPath .build/dd test
.build/dd/Build/Products/Release/scribe.app/Contents/MacOS/scribe --eval-cleanup [model-folder]
```

The Whisper regression tests need `ggml-small.en.bin` downloaded and are skipped otherwise. `--eval-cleanup` runs 20 sample transcripts through the cleanup model and prints pass/fail and latency.

Latest measurements on the owner's Mac (Release):

| What | Result |
| --- | --- |
| small.en, 11 s clip | 250 ms, exact transcript |
| First live text after speech starts | 0.67 s |
| Cleanup eval, Qwen3 1.7B | 18/20, 25-word cleanup 0.91 s |
| Cleanup eval, Qwen3 4B Instruct | 18/20, 25-word cleanup 2.15 s |
