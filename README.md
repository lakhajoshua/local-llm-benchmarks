# local-llm-benchmarks

How much does quantization actually buy you on a consumer GPU? This repo measures speed and VRAM for open-weight models running locally under Ollama, and keeps a sample answer from each so the output can be compared too.

*Personal lab project, not production.*

## Results: RTX 5090, December 2026

| | |
|---|---|
| GPU | NVIDIA GeForce RTX 5090, 32 GB (driver 621.24) |
| CPU | AMD Ryzen 7 5800X3D |
| Runtime | Ollama 0.40.21, Windows |
| Settings | temperature 0, fixed seed, `num_ctx` 4096, 256 output tokens, median of 3 runs |

| Model | Loaded size (GB) | On GPU | Generation tok/s | Prompt tok/s |
|---|---:|---:|---:|---:|
| `llama3.1:8b-instruct-q4_K_M` | 4.92 | 100% | **246.2** | 4,381 |
| `llama3.1:8b-instruct-q8_0` | 8.04 | 100% | **166.1** | 3,674 |
| `llama3.1:8b-instruct-fp16` | 14.60 | 100% | **97.8** | 3,002 |
| `qwen2.5:14b-instruct-q4_K_M` | 8.83 | 100% | **142.3** | 4,227 |
| `qwen2.5:32b-instruct-q4_K_M` | 19.28 | 100% | **70.6** | 2,763 |

Raw data: [`results/results.csv`](results/results.csv) (every run). Sample answers: [`results/`](results/).

## What the numbers say

**1. Generation speed is set by memory, not by parameter count.**
Multiply each model's loaded size by its generation speed and you get roughly the same number every time:

| Model | GB × tok/s |
|---|---:|
| 8B q4_K_M | 1,211 |
| 8B q8_0 | 1,335 |
| 8B fp16 | 1,428 |
| 14B q4_K_M | 1,257 |
| 32B q4_K_M | 1,361 |

That's the effective memory bandwidth: each generated token reads the whole model from VRAM once. The RTX 5090 is rated at about 1,792 GB/s, so these runs reach 68–80% of it. In practice that gives you a rule of thumb you can use *before* downloading anything:

> tokens per second ≈ 0.75 × GPU memory bandwidth (GB/s) ÷ model size (GB)

The Qwen 14B at 4-bit (8.8 GB) and the Llama 8B at 8-bit (8.0 GB) prove the point. One model has almost twice the parameters, but their memory footprints are close, and so are their speeds (142 vs 166 tok/s).

**2. Quantization costs less speed than it saves in size.**
Going from 4-bit to fp16 makes the 8B model 3.0× bigger but only 2.5× slower. The smallest model gets the least out of the card (1,211 GB/s), likely because fixed per-token overhead counts for more when there's less data to move.

**3. fp16 is the worst deal on the table.**
The fp16 8B takes 14.6 GB and runs at 98 tok/s. The 14B at 4-bit takes 8.8 GB and runs at 142 tok/s. Unless you specifically need unquantized weights, a larger quantized model is usually the better use of VRAM.

**4. 32 GB comfortably fits a 32B model.**
The Qwen 32B at 4-bit loads entirely on the GPU with about 12 GB to spare for longer context. At 70 tok/s it's far faster than anyone reads (5–10 words a second).

## Caveats

- **Speed, not quality.** 256 output tokens isn't enough to judge answer quality, so the sample answers are a sanity check, not a score. Even so, they're worth reading. The 8B (4-bit) and the 32B both gave the Windows 10 Settings path ("Update & Security"), which Windows 11 no longer has. The 32B also pointed at `%windir%\WindowsUpdate.log`, which on current Windows has to be generated with `Get-WindowsUpdateLog` first. The output is fluent, and it still needs checking.
- **Load times are left out.** They ranged from 23 to 57 seconds and didn't follow model size, which points to disk and file-cache effects on first load rather than anything about the model. They're still in the CSV.
- **The prompt is short** (about 30 tokens), so prompt tok/s says little about long-document throughput. The first timed run of each Llama model also showed a cold-start dip in prompt speed (1–7 tok/s). The medians absorb it.
- **"Loaded size" comes from Ollama's `/api/ps`.** It includes the KV cache and buffers for a 4,096-token context, not just the weights, so the bandwidth figures are approximate.
- **Every model ran 100% on the GPU,** so system RAM and CPU didn't affect these numbers.

## How it works

[`Invoke-OllamaBenchmark.ps1`](Invoke-OllamaBenchmark.ps1) drives Ollama's REST API. For each model tag:

- It unloads everything, then cold-loads the model and records the load time.
- It runs one warm-up, then N timed runs with the same prompt (temperature 0, fixed seed, fixed output length and context).
- It records generation and prompt speed using Ollama's own `eval_count` and `eval_duration` counters, not wall-clock time.
- It records the model's VRAM footprint and GPU share from `/api/ps`, plus GPU and driver details from `nvidia-smi`.
- It saves one sample answer per model.

It writes `results/results.csv` (every run) and `results/results.md` (median per model).

## Run it

```powershell
$models = 'llama3.1:8b-instruct-q4_K_M','llama3.1:8b-instruct-q8_0','llama3.1:8b-instruct-fp16',
          'qwen2.5:14b-instruct-q4_K_M','qwen2.5:32b-instruct-q4_K_M'
$models | ForEach-Object { ollama pull $_ }
./Invoke-OllamaBenchmark.ps1 -Models $models -Runs 3
```

Options: `-Runs` (default 3), `-NumPredict` (output tokens, default 256), `-NumCtx` (context, default 4096), `-Prompt`, `-OllamaUrl`.

## Next

- Push a model past 32 GB (for example a 70B at 4-bit) to measure how much speed drops once layers spill to system RAM.
- Longer prompts and contexts, to test prompt throughput and KV-cache growth.
- A small graded question set, so quality can be compared alongside speed.

## Licence

MIT
