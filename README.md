# Scribe

A menu bar Mac app for local dictation. Hold **Right Option**, speak, let go, and the cleaned-up text is pasted at your cursor in any app.

- **Private:** speech recognition (whisper.cpp) and cleanup (a small MLX LLM) both run on your Mac. The only network use is downloading models from Hugging Face. No transcript text is ever written to disk or to the logs.
- **Fast:** about 1 second from releasing the key to pasted text for a typical sentence on an M-series MacBook Air.
- **Light:** nothing runs while idle. The microphone is only on while you hold the key, and models unload after a few idle minutes.

There is no prebuilt download yet. You build it yourself in Xcode, which takes a few minutes.

## Requirements

- Apple silicon Mac (M1 or later) running macOS 26 (Tahoe) or later
- Xcode 27 or later
- CMake: `brew install cmake`
- Xcode's Metal Toolchain, which MLX needs: `xcodebuild -downloadComponent MetalToolchain`
- About 1.5 GB of disk space for the recommended models (more for the larger ones)

## Build and install

```sh
git clone https://github.com/TechnoTalksDev/scribe.git
cd scribe
scripts/build_whisper.sh   # ~20 s: builds Frameworks/whisper.xcframework (macOS only, static)
xcodebuild -project scribe.xcodeproj -scheme scribe -configuration Release -derivedDataPath .build/dd build
ditto .build/dd/Build/Products/Release/scribe.app /Applications/Scribe.app
open /Applications/Scribe.app
```

If `xcodebuild` complains that it needs Xcode rather than the Command Line Tools, either run `sudo xcode-select -s /Applications/Xcode.app` or prefix the commands with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

The first build resolves the Swift packages (mlx-swift-lm, swift-huggingface, swift-transformers) and takes a few minutes.

**Why Release and /Applications?** MLX is about 1.6× slower in Debug builds. Running from a fixed location in /Applications keeps macOS permission grants attached to the same app. For development you can also open `scribe.xcodeproj` and press ⌘R.

### Signing

The project uses "Sign to Run Locally" (ad-hoc), so it builds without an Apple account. The catch: macOS ties permissions to the app's signature, and every ad-hoc rebuild gets a new one, so after you rebuild you may need to grant Input Monitoring and Accessibility again (see Troubleshooting).

To avoid that, open the project in Xcode, select the **scribe** target → **Signing & Capabilities**, and pick your Personal Team (a free Apple ID works). Rebuilds then keep a stable identity.

## First run

Scribe has no Dock icon. Look for the waveform icon in the menu bar.

1. Click it → **Settings…** → **Models**.
2. Select **Small (English)** for speech and **Qwen3 1.7B** for cleanup. Selecting a model downloads it.
3. In **General**, grant the three permissions below. Each row has a button that opens the right System Settings pane.
4. Click into any text field, hold Right Option, speak, and let go.

| Permission | Why |
| --- | --- |
| Microphone | Records while you hold the key |
| Input Monitoring | Notices the dictation key in any app |
| Accessibility | Pastes with a synthetic ⌘V |

Without Accessibility the text is left on the clipboard and the overlay says "Copied". In password fields Scribe never pastes; it copies the text and tells you. Your previous clipboard contents are restored after a paste.

## Using it

- **Hold** Right Option to record. A glass pill near the bottom of the screen shows the live transcript.
- **Release** to finish. The text is cleaned up (filler words, false starts and self-corrections removed) and pasted.
- **Press Esc** or any other key while holding to cancel. A quick tap under 0.3 s is ignored.
- The hotkey can be changed to Left Option, Right Command or Fn in **Settings → General**.

Settings also let you turn cleanup off, change when live text shows, preload models at launch, change the idle unload time, launch at login, and edit the cleanup prompt. The **Stats** tab shows words dictated, speaking pace, estimated time saved and average latency.

### Choosing models

| Speech model | Size | Notes |
| --- | --- | --- |
| Tiny / Base (English) | 78 / 148 MB | Fastest, least accurate |
| **Small (English)** | 488 MB | Recommended |
| Medium (English) / Large v3 Turbo | ~1.6 GB | More accurate, slower, more battery |

| Cleanup model | Size | Notes |
| --- | --- | --- |
| Qwen3 0.6B | 351 MB | Fastest, weakest |
| **Qwen3 1.7B** | 984 MB | Recommended |
| Qwen3 4B Instruct | 2.3 GB | Fewer mistakes, about 2× slower |
| None | | Pastes the raw transcript |

You can also add any MLX model from Hugging Face by its repo ID in the Models tab. The built-in list lives in `scribe/Models/catalog.json`.

Models are stored in `~/Library/Application Support/Scribe/Models/`. Usage counters (never any text) are in `~/Library/Application Support/Scribe/stats.json`. To uninstall, delete the app and that `Scribe` folder.

## Troubleshooting

**I can't turn on Input Monitoring or Accessibility, or the toggle is on but nothing happens.** This usually follows a rebuild, because the stored grant belongs to the old signature. Quit Scribe, reset its entries, then reopen it and grant them again:

```sh
tccutil reset ListenEvent local.scribe.app
tccutil reset Accessibility local.scribe.app
```

**The first dictation is slow.** The models load on first use and after the idle unload, which takes a few seconds (the overlay says "Loading"). Turn on **Preload models at launch** or set **Unload models after idle** to Never.

**Fn opens the emoji picker.** Change "Press 🌐 key to" in System Settings → Keyboard, or use another hotkey.

**What happened?** Scribe logs session steps and timings (never your words):

```sh
log show --last 1h --predicate 'subsystem == "local.scribe"'
```

## How it works

```
hold key → AudioCapture (16 kHz mono) → LiveTranscriber (partial text in the glass pill)
release  → WhisperEngine final pass → MLXTextCleaner (4 s limit, validated) → TextInserter (paste, restore clipboard)
```

`App/AppCoordinator.swift` runs the session as a small state machine. Every other piece sits behind a protocol (`SpeechRecognizer`, `TextCleaner`, `TextInserting`, `AudioSource`) so it can be swapped or faked in tests.

| Folder | What's there |
| --- | --- |
| `App/` | `AppCoordinator` (session flow), `SessionState` |
| `Input/` | `HotkeyMonitor` (event tap for the modifier key) |
| `Audio/` | `AudioCapture`, `RingBuffer` |
| `Speech/` | `WhisperEngine`, `LiveTranscriber`, transcript filter |
| `Cleanup/` | `MLXTextCleaner`, `CleanupPrompt` (prompt and validation), `CleanupEval` |
| `Output/` | `TextInserter` |
| `Models/` | `catalog.json`, `ModelStore`, `FileDownload` |
| `Stats/` | `StatsStore` |
| `Support/` | settings, permissions, power state, logging |
| `UI/` | overlay pill, menu, Settings tabs |

The original build plan is in [`docs/plan.md`](docs/plan.md).

### Design choices

- **Whisper**: greedy decoding (beam search was slower and gave the same text), English only, Silero VAD built into whisper.cpp, plus a small energy gate so silence never reaches the model. The final pass covers the whole recording.
- **Live text** refreshes every 0.7 s on power and 1.2 s on battery, half as often when the Mac is hot, and turns off in Low Power Mode (setting: Automatic).
- **Cleanup** uses the model's chat template with thinking turned off and temperature 0. It falls back to the raw transcript when the output is empty, much longer or shorter than the input, a refusal, or later than 4 s.

## Tests and evals

```sh
xcodebuild -project scribe.xcodeproj -scheme scribe -derivedDataPath .build/dd test
.build/dd/Build/Products/Release/scribe.app/Contents/MacOS/scribe --eval-cleanup [model-folder]
```

The Whisper regression tests need `ggml-small.en.bin` downloaded through the app and are skipped otherwise. `--eval-cleanup` runs 20 sample transcripts through the cleanup model and prints pass/fail and latency.

Measured on an M-series MacBook Air with 24 GB of memory (Release build):

| What | Result |
| --- | --- |
| small.en, 11 s clip | 250 ms, exact transcript |
| First live text after speech starts | 0.67 s |
| Release to pasted text, 12 s of speech | 1.6 s (transcribe 0.6 s, cleanup 0.9 s) |
| Cleanup eval, Qwen3 1.7B | 18/20, 25-word cleanup 0.91 s |
| Cleanup eval, Qwen3 4B Instruct | 18/20, 25-word cleanup 2.15 s |
| Idle CPU | 0% |
