# GGUF (llama.cpp) vs MLX for cleanup

Issue [#1](https://github.com/TechnoTalksDev/scribe-mlx/issues/1) asked whether the cleanup models should be GGUF on llama.cpp or MLX, for inference speed on our short prompts and for startup time.

**Decision: stay on MLX.** It is faster than llama.cpp on every model, per cleanup and at startup, with the same or better eval score. The larger win was elsewhere: about 70% of each cleanup was re-reading the same ~600-token system prompt and examples. `MLXTextCleaner` now keeps their KV cache and only processes the transcript, which makes cleanup about 2.5× faster with identical output.

## Setup

- Apple M5, 24 GB, macOS 27. Runtimes: mlx-lm 0.32.2 (MLX 0.32.5), llama.cpp build 12977 (`llama-server`, `-ngl 99`), the app's mlx-swift-lm 3.33.0.
- Models: `mlx-community/*-4bit` against `unsloth/*-GGUF` `Q4_K_M` of Qwen3 0.6B, Qwen3 1.7B and Qwen3 4B Instruct 2507.
- The exact app prompt (system prompt, 7 example turns, wrapped transcript), thinking off, temperature 0, the app's token budget. Both runtimes tokenize it to the same 606 to 610 tokens.
- The 26 `--eval-cleanup` samples, scored the same way as `CleanupEval`. Times are medians. Harness: `scripts/bench_gguf_vs_mlx.py`.

## Per cleanup, same prompt every time (what the app did before)

| Model | Runtime | Eval (corrections) | Median cleanup | Prefill | Decode | 25-word cleanup | Memory |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Qwen3 0.6B | **MLX** | 21/26 (7/10) | **111 ms** | 68 ms | 262 tok/s | **185 ms** | 0.94 GB |
| | GGUF | 20/26 (6/10) | 178 ms | 128 ms | 196 tok/s | 309 ms | 1.01 GB |
| Qwen3 1.7B | **MLX** | 20/26 (6/10) | **300 ms** | 202 ms | 116 tok/s | **466 ms** | 1.67 GB |
| | GGUF | 19/26 (5/10) | 428 ms | 321 ms | 94 tok/s | 663 ms | 1.71 GB |
| Qwen3 4B Instruct | **MLX** | 25/26 (10/10) | **762 ms** | 544 ms | 50 tok/s | **1.12 s** | 2.99 GB |
| | GGUF | 25/26 (10/10) | 1062 ms | 821 ms | 45 tok/s | 1.49 s | 3.19 GB |

MLX prefills 1.5 to 1.9× faster and decodes 10 to 35% faster. Memory is MLX peak allocation against `llama-server` RSS, so it's only roughly comparable.

## With the fixed prompt prefix cached

| Model | MLX | GGUF (`cache_prompt`) |
| --- | --- | --- |
| Qwen3 0.6B | **58 ms** | 71 ms |
| Qwen3 1.7B | **136 ms** | 163 ms |
| Qwen3 4B Instruct | **295 ms** | 364 ms |

Eval scores are unchanged in both runtimes. llama.cpp's server caches the prefix by default, so a naive comparison against the app's uncached MLX path would have favoured GGUF. Like for like, MLX still wins.

## Startup (fresh process, model files in the disk cache, median of 3)

| Model | MLX load + first cleanup | GGUF load + first cleanup |
| --- | --- | --- |
| Qwen3 0.6B | 0.27 + 0.10 = **0.37 s** | 0.25 + 0.13 = 0.38 s |
| Qwen3 1.7B | 0.30 + 0.23 = **0.53 s** | 0.31 + 0.35 = 0.66 s |
| Qwen3 4B Instruct | 0.35 + 0.56 = **0.91 s** | 0.47 + 0.83 = 1.30 s |

MLX loads weights lazily, so its first cleanup absorbs part of the load. The sum is what matters. The GGUF load includes spawning `llama-server`. In the app (Swift), the 4B model takes 0.27 s to load plus 0.7 s for the first cleanup.

## In the app, before and after the prefix cache

`--eval-cleanup`, Release build, two runs each (they agreed within 10%):

| Model | Median cleanup | 25-word cleanup | 212-word cleanup | Eval |
| --- | --- | --- | --- | --- |
| Qwen3 0.6B | 122 → **70 ms** | 0.22 → **0.17 s** | 1.27 → 1.25 s | 21/26, unchanged |
| Qwen3 1.7B | 337 → **156 ms** | 0.53 → **0.36 s** | 2.87 → 2.62 s | 20/26, unchanged |
| Qwen3 4B Instruct | 822 → **316 ms** | 1.25 → **0.77 s** | 6.6 → 5.9 s | 25/26, unchanged |

All 78 sample outputs are identical before and after. Long dictation gains less because its time goes to generating the output.

## Why not switch anyway

- No speed or startup gain at any size, and quality is the same or slightly lower.
- It would add a second native dependency (llama.cpp, alongside whisper.cpp's ggml), a different model format and download path, and drop the existing `mlx-community` catalog and custom model support.
