# Lab 2c: shared instructions, with the cache cold or warm

Same box, images, model and client as lab 2 (g6.xlarge, L4 24 GB; vLLM v0.35.0 and SGLang v1.0.1 pinned by digest; `Qwen/Qwen2.5-7B-Instruct` BF16; AIPerf 0.15.0). Only the way requests arrive changes.

The idea came from a reader's comment on the lab 2 post: when all requests arrive together, several of them may prefill the shared instructions before the first one has put them in the cache. Sending one request ahead of the rest separates cache reuse from the scheduler.

## Questions

1. In lab 2's prefix test (2,000-token shared system prompt, 200-token question, 128 out), how much of the time to first token at c=16 and c=64 came from a cold cache at the start?
2. With the cache warm before the burst, does the gap between vLLM and SGLang close?
3. With spaced arrivals (2 and 4 requests per second), what does the first token cost when the cache fills early?
4. Lab 2 ran c=64 15 s after c=16 with the same seed, so the same shared prompt. Did c=64 start with a warm cache?

## Cases

Every case starts with the prefix cache emptied (vLLM `POST /reset_prefix_cache`, SGLang `POST /flush_cache`).

| Case | AIPerf flags (on top of the lab 2 prefix load) | What it shows |
| ---- | ---------------------------------------------- | ------------- |
| burst | `--concurrency c --request-count n`, as in lab 2 | the lab 2 numbers again, now from a known cold cache |
| primer | burst plus `--warmup-request-count 1 --warmup-concurrency 1` | one request runs and finishes first, so the burst finds the cache warm |
| rate 2, rate 4 | `--request-rate 2` or `4 --arrival-pattern constant --concurrency 64 --request-count 256` | spaced arrivals, closer to real traffic |
| mixed | SGLang with `--enable-mixed-chunk`, burst and primer at c=64 | the scheduler effect with the cache out of the way |
| off (optional) | cache off on both engines, burst at c=64 | lab 2's control runs again, on the same box and day |

c and n are lab 2's: c=16 with 200 requests and c=64 with 256. AIPerf keeps the warm-up request out of the reported numbers.

## What is measured

| Measure | From |
| ------- | ---- |
| Throughput, TTFT p50 and p95, ITL p50 | AIPerf summary (`profile_export_aiperf.json`), one line per case in the phase output |
| First wave against the rest | AIPerf per-request records (`profile_export.jsonl`): TTFT of the first c requests by start time, against the others. `analyse.py` |
| Cache hit | the engine's own counters before and after each case: vLLM `vllm:prefix_cache_hits` / `vllm:prefix_cache_queries`, SGLang `sglang:cached_tokens_total` / `sglang:prompt_tokens_total`. In `cache.csv`; the primer request is included |
| Queue and KV use over time | the lab 2 sampler, every 2 s, with start and end marks per case |

## How to read it

| Result | Meaning |
| ------ | ------- |
| In burst, the first wave waits far longer than the rest, and primer removes most of the gap | the cold cache at the start explains the p95 in lab 2 |
| The vLLM and SGLang gap stays in primer, and closes in mixed | the scheduler default explains it |
| The gap stays in primer and in mixed | something else; look at the sampler queue and batch size |
| Cache hit in burst is well below primer | several requests prefilled the shared prompt at once |

## Run order

1. In `infra/ec2-gpu-box`:

   ```bash
   terraform plan -out=lab.tfplan -var lab=lab-02c -var root_volume_gb=200 -var availability_zone=us-east-1a
   terraform apply lab.tfplan
   ```

   Check the spot placement score for the zone first, as in lab 2. Auto-shutdown stays at 240 min.
2. Wait for the instance to be online in Systems Manager, then `./push.sh`.
3. `./phase.sh setup`, `./phase.sh vllm`, `./phase.sh sglang`, `./phase.sh mixed`, and `./phase.sh off` if wanted.
4. `./fetch.sh ../../results/lab-02c-prefix-arrivals`, then `python3 analyse.py ../../results/lab-02c-prefix-arrivals`.
5. `terraform destroy -var lab=lab-02c`, then `../../infra/verify-clean.sh`.

| Phase | Time, roughly |
| ----- | ------------- |
| setup | 8 min |
| vllm | 13 min (start, 6 cases) |
| sglang | 13 min |
| mixed | 6 min |
| off (optional) | 8 min (two starts, one case each) |
| deploy, push, fetch, destroy | 20 min |

About 1 h 10 min at 0.62 to 0.68 USD/h spot in us-east-1: about 0.8 USD.

## Files

| File | Runs on | What |
| ---- | ------- | ---- |
| `lib.sh` | instance | lab 2b's engine start, sampler and `bench`, plus `flush`, `cache_counters` and `cases` |
| `run-*.sh` | instance | one phase each |
| `ssm.sh`, `push.sh`, `phase.sh`, `fetch.sh` | your machine | run commands and copy files over SSM, no inbound ports |
| `analyse.py` | your machine | the first-wave table from the fetched records |

vLLM needs `VLLM_SERVER_DEV_MODE=1` for `/reset_prefix_cache`. That also turns on its other dev routes. Here the port is bound to 127.0.0.1 on an instance with no inbound rules, so nothing outside the instance can reach them. Don't copy this setting to a shared server.
