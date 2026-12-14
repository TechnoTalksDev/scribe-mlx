<p align="center">
  <img src="docs/images/icon.png" width="128" alt="Scribe app icon">
</p>

<h1 align="center">scribe-mlx</h1>

<p align="center"><b>Fast, local Wispr Flow for Apple silicon.</b></p>

A menu bar app for local dictation on Apple silicon Macs. Hold **Right Option**, speak, let go, and the cleaned-up text is pasted at your cursor in any app.

- **Private:** speech recognition (whisper.cpp) and cleanup (a small MLX LLM) run on your Mac. Audio and text never leave it. The network is used only to download models from Hugging Face, check for updates, and send [anonymous usage stats](#anonymous-usage-stats) (which you can turn off).
- **Fast:** about 1 second from releasing the key to pasted text for a typical sentence.
- **Light:** nothing runs while idle. The microphone is only on while you hold the key, and models unload after a few idle minutes.

## Install

[Download Scribe.dmg](https://github.com/TechnoTalksDev/scribe-mlx/releases/latest/download/Scribe.dmg), open it and drag **Scribe** into Applications. It's signed and notarized, and updates itself (Settings → General → Check for Updates…).

To build it yourself instead, read on.

## Requirements

- Apple silicon Mac (M1 or later) running macOS 26 (Tahoe) or later
- Xcode 27 or later
- CMake: `brew install cmake`
- Xcode's Metal Toolchain, which MLX needs: `xcodebuild -downloadComponent MetalToolchain`
- About 3 GB of disk space for the recommended models (more for the larger ones)

## Build and install

```sh
git clone https://github.com/TechnoTalksDev/scribe-mlx.git
cd scribe-mlx
scripts/build_whisper.sh   # builds whisper.cpp into Frameworks/
scripts/install.sh         # builds Release, installs to /Applications and launches it
```

Run `scripts/install.sh` again to update. Settings, models and stats are kept.

The first build downloads the Swift packages and takes a few minutes. If `xcodebuild` says it needs Xcode rather than the Command Line Tools, run `sudo xcode-select -s /Applications/Xcode.app` first.

Use a Release build: MLX is about 1.6× slower in Debug. For development you can also open `scribe.xcodeproj` and press ⌘R.

### Signing

The project uses "Sign to Run Locally", so it builds without an Apple account. macOS ties permissions to the app's signature and location, and each of these builds gets a new signature, so after a rebuild you may need to grant Input Monitoring and Accessibility again (see Troubleshooting). Installing to the same place in /Applications each time helps.

To avoid this, sign with your Apple ID (a free one works). Add it in Xcode → Settings → Accounts and create an Apple Development certificate there. `scripts/install.sh` picks up its Team ID from your keychain automatically; to choose a different team, run:

```sh
DEVELOPMENT_TEAM=<your team id> scripts/install.sh
```

Grant the permissions once more after the first signed install; later updates keep them. If Xcode says the bundle ID is unavailable for your team, change `PRODUCT_BUNDLE_IDENTIFIER` in the project to your own.

## First run

Look for the waveform icon in the menu bar.

1. Click it → **Settings…** → **Models**.
2. Select **Small (English)** for speech and **Qwen3 4B Instruct** for cleanup. Selecting a model downloads it.
3. In **General**, grant the three permissions below. Each one has a button that opens the right System Settings pane.
4. Click into any text field and try it.

| Permission | Why |
| --- | --- |
| Microphone | Records while you hold the key |
| Input Monitoring | Notices the dictation key in any app |
| Accessibility | Pastes with a synthetic ⌘V |

Without Accessibility, or in a password field, Scribe leaves the text on the clipboard and the overlay says "Copied". After a normal paste, your previous clipboard contents are restored.

## Using it

- **Hold** Right Option to record. A pill near the bottom of the screen shows the live transcript.
- **Release** to finish. Filler words, false starts and self-corrections are removed, and the text is pasted.
- **Press Esc** (or any other key) while holding to cancel. Taps shorter than 0.3 s are ignored.

**Settings → General** lets you change the hotkey (Left Option, Right Command or Fn), turn cleanup off, choose when live text shows, preload models, change the idle unload time, launch at login, and edit the cleanup prompt. **Stats** shows words dictated, speaking pace, estimated time saved and average latency.

### Choosing models

| Speech model | Size | Notes |
| --- | --- | --- |
| Tiny / Base (English) | 78 / 148 MB | Fastest, least accurate |
| **Small (English)** | 488 MB | Recommended |
| Medium (English) / Large v3 Turbo | ~1.6 GB | More accurate, slower, more battery |

| Cleanup model | Size | Notes |
| --- | --- | --- |
| Qwen3 0.6B | 351 MB | Fastest, weakest |
| Qwen3 1.7B | 984 MB | About 2.5× faster, but often keeps the wrong half of a self-correction |
| **Qwen3 4B Instruct** | 2.3 GB | Recommended |
| None | | Pastes the raw transcript |

You can also add any MLX model from Hugging Face by its repo ID in the Models tab. The built-in list is in `scribe/Models/catalog.json`.

Models and usage counters are stored in `~/Library/Application Support/Scribe/`. To uninstall, delete the app and that folder.

## Troubleshooting

**I can't turn on Input Monitoring or Accessibility, or it's on but nothing happens.** The stored permission belongs to an older build. Quit Scribe, reset it, then reopen Scribe and grant it again:

```sh
tccutil reset ListenEvent com.technotalksdev.scribe
tccutil reset Accessibility com.technotalksdev.scribe
```

**The first dictation is slow.** Models take a few seconds to load the first time and after an idle unload (the overlay says "Loading"). Turn on **Preload models at launch** or set **Unload models after idle** to Never.

**Fn opens the emoji picker.** Change "Press 🌐 key to" in System Settings → Keyboard, or use another hotkey.

**Something else went wrong.** Scribe logs each step and its timing:

```sh
log show --last 1h --predicate 'subsystem == "local.scribe"'
```

## How it works

```
hold key → AudioCapture (16 kHz mono) → LiveTranscriber (partial text in the glass pill)
release  → WhisperEngine final pass → MLXTextCleaner → TextInserter (paste, restore clipboard)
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

### Design choices

- **Whisper**: greedy decoding (beam search was slower with the same text), English only, and whisper.cpp's built-in Silero VAD plus a small energy gate so silence never reaches the model.
- **Live text** refreshes every 0.7 s on power and 1.2 s on battery, half as often when the Mac is hot, and turns off in Low Power Mode (setting: Automatic).
- **Cleanup** runs at temperature 0 with thinking turned off. The raw transcript is pasted instead when the output is empty, much longer or shorter than the input, a refusal, or too slow (the limit grows with length: 4 s for short dictation, about 12 s for 200 words).

## Tests and evals

```sh
xcodebuild -project scribe.xcodeproj -scheme scribe -derivedDataPath .build/dd test
.build/dd/Build/Products/Release/scribe.app/Contents/MacOS/scribe --eval-cleanup [model-folder]
```

The Whisper tests run only once Small (English) has been downloaded in the app. `--eval-cleanup` runs 26 sample transcripts through the cleanup model and prints pass/fail and latency. A self-correction sample fails if the retracted word ("two" in "two no three") is still in the output. Why MLX and not llama.cpp/GGUF: [docs/gguf-vs-mlx.md](docs/gguf-vs-mlx.md).

Measured on an M-series MacBook Air with 24 GB of memory (Release build):

| What | Result |
| --- | --- |
| small.en, 11 s clip | 250 ms, exact transcript |
| First live text after speech starts | 0.67 s |
| Release to pasted text, 12 s of speech | 1.6 s (transcribe 0.6 s, cleanup 0.9 s) |
| Cleanup eval, Qwen3 4B Instruct | 25/26, self-corrections 10/10, 25-word cleanup 0.8 s (M5) |
| Cleanup eval, Qwen3 1.7B | 20/26, self-corrections 6/10, 25-word cleanup 0.4 s (M5) |
| Idle CPU | 0% |

## Anonymous usage stats

Release builds send a few anonymous stats to help improve Scribe. Turn them off in Settings → General → Privacy. Builds from source send nothing.

- App version, macOS version, Mac model, chip (e.g. M3 Pro), memory size and locale
- Which speech and cleanup models you use, and whether cleanup and live text are on
- Which features you use (dictating, checking for updates, downloading a model)
- No audio, transcripts, text, or user or device ID. The server derives a country from your IP address and doesn't store the address.
