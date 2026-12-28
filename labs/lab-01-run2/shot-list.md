# Lab 1 run 2: video shot list

Output: one MP4 of 60 to 90 seconds, 1280x720, no audio, plus a GIF of about 15 seconds.
Terminal shots: `asciinema rec --headless --window-size 110x30`, every command piped through `./mask.sh`, rendered with `agg`.
Console shots: Playwright `browser_start_video` (1280x720), `mask.js` run after every page load. Sped up with `ffmpeg`.

| # | Shot | Source | Length in final cut |
| - | ---- | ------ | ------------------- |
| 1 | Title card: "One GPU, one hour: serving an LLM on AWS" | Rendered PNG | 3 s |
| 2 | `terraform apply lab.tfplan` | Terminal | 6 s |
| 3 | EC2 console: the g6.xlarge instance running | Console | 6 s |
| 4 | Instance security group: no inbound rules | Console | 4 s |
| 5 | Session Manager: `nvidia-smi` shows the L4 | Terminal (`AWS-StartInteractiveCommand`) | 5 s |
| 6 | vLLM startup: the KV cache line | Terminal | 5 s |
| 7 | Load ramp: queue, KV use and GPU use every 2 s | Terminal (`watch`) during c=64 and c=128 | 12 s |
| 8 | Bench summary lines for BF16, AWQ, FP8 KV | Terminal | 6 s |
| 9 | Charts A to D | Rendered PNGs | 16 s |
| 10 | Quality: BF16 vs AWQ vs FP8 KV scores | Rendered PNG | 5 s |
| 11 | `terraform destroy` and `verify-clean.sh` prints CLEAN | Terminal | 6 s |
| 12 | EC2 console: instance terminated | Console | 3 s |
| 13 | End card: repo and post links | Rendered PNG | 3 s |

Before release: check every frame for account IDs, resource IDs, IPs, names and email addresses.
