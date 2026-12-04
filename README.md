# local-llm-benchmarks

How much quantization can a consumer GPU take? This repo measures the trade-off between speed, VRAM and answer quality when you run open-weight models locally with Ollama.

*Personal lab project, not production. Results and write-up are in progress.*

## What it measures

[`Invoke-OllamaBenchmark.ps1`](Invoke-OllamaBenchmark.ps1) drives Ollama's REST API. For each model tag:

- It starts from a cold load and records the load time.
- It runs one warm-up, then N timed runs with the same prompt (temperature 0, fixed seed, fixed output length and context).
- It records generation and prompt speed in tokens per second, using Ollama's own `eval_count` and `eval_duration` counters rather than wall-clock time.
- It records the model's VRAM footprint and how much of it fits on the GPU, from `/api/ps`, plus GPU and driver details from `nvidia-smi`.
- It saves one sample answer per model so quality can be compared side by side.

It writes `results/results.csv` (every run) and `results/results.md` (median per model, as a table).

## Run it

```powershell
ollama pull llama3.1:8b-instruct-q4_K_M
ollama pull llama3.1:8b-instruct-q8_0
./Invoke-OllamaBenchmark.ps1 -Models 'llama3.1:8b-instruct-q4_K_M','llama3.1:8b-instruct-q8_0' -Runs 3
```

Options: `-NumPredict` (output tokens, default 256), `-NumCtx` (context, default 4096), `-Prompt`, `-OllamaUrl`.

## Licence

MIT
