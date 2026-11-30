# 39ab65a2: request a Mac check of the CPU-fallback guard

**Branch:** `feat/2310-apple-gpu-worker` at `39ab65a2`, pushed to the fork. Two later commits, `f2a95b9e` (pins the macOS CI job to Python 3.12) and `a0710a66` (isolates a ROCm test), touch only CI and tests, so this check runs at `39ab65a2`.

## What changed since `06be2c1a`

The maintainer (Dan) reviewed PR #2322 on 2026-11-29 with "changes requested":

- He settled all five decisions. The decline TTL is now 24 hours.
- He ported the broker changes to the new native Python API (`src/euroeval_api/`).
- He asked for one code change: a plain `euroeval` run on a Mac must fail clearly instead
  of letting vLLM fall back to the CPU.

Commits since then:

| Commit | Change |
|---|---|
| `f2804b69` | Merge of `main` (#2328, #2330). Dan's decline code is ported to the native Redis client and otherwise unchanged |
| `8d9deb3a` | **The guard.** On macOS, `VLLMModel` refuses to evaluate if vLLM chose its CPU platform. It raises `NeedsSystemDependency`, naming vllm-metal and the fixes |
| `39ab65a2` | A review test: an `unattested` result passes review |

## What to run

**No live worker:** do not start `euroeval-worker`. The broker isn't deployed with these
changes yet. The script never starts the worker and never contacts the broker.

Run [`briefs/2026-12-01-mac-guard-check.sh`](../briefs/2026-12-01-mac-guard-check.sh). It
reuses the memory-guard harness [`briefs/mac-run-h.py`](../briefs/mac-run-h.py) and the
`u` helper [`briefs/mac-run-compute-u.py`](../briefs/mac-run-compute-u.py).

1. **Checkout and install.** A worktree at
   `~/Developer/worktrees/EuroEval/2310-mac-run-39ab65a2`, or a fresh clone at that path,
   then `make install`. The `.env` prompts take empty answers.
2. **Five fresh-process runs** of
   `euroeval --model Qwen/Qwen3-0.6B#no-thinking --dataset sst5 --zero-shot --num-iterations 1`.
   Each runs in its own directory, so EuroEval's results file is per run:

   | Case | Environment | Errors | Pass |
   |---|---|---|---|
   | c1 | `VLLM_PLUGINS=none` | default | the guard's message is logged; no results file; no scores; no harness stop |
   | c2 | `VLLM_PLUGINS=none` | `--raise-errors` | non-zero exit; the message is shown; no results; no scores |
   | c3 | `VLLM_TARGET_DEVICE=cpu` | default | as c1 |
   | c4 | `VLLM_TARGET_DEVICE=cpu` | `--raise-errors` | as c2 |
   | c5 | neither | default, at the worker's `u` | exit 0; runs on the GPU (`MLX device set to: Device(gpu`); scores logged; exactly one SST-5 result; no guard message |

3. **Summary.** `summary.txt` gives PASS or FAIL per case and ends with a `failures:`
   line. The script exits non-zero if any case fails.

Results go to `mac-results/guard-39ab65a2-<ram>gb/`. The script refuses to overwrite an
existing results folder.

**Writes outside its own folders.**
- `make install` may install or update user-level uv and Rust tooling.
- It downloads the model into the Hugging Face cache.
- A reused checkout must already be at `39ab65a2`. npm's `package-lock.json` churn there
  is expected.

## 64 GB Mac (local agent)

1. Pull `coord/2310`. Close heavy apps.
2. From the `coord/2310` checkout, run this in bash. The last line records the script's own
   exit status, which the pipe would otherwise hide:

   ```bash
   yes '' | bash communication/2310/briefs/2026-12-01-mac-guard-check.sh 2>&1 | tee /tmp/ee-2310-guard.txt
   echo "script exit: ${PIPESTATUS[1]}"
   ```

   It takes about 10–20 minutes.
3. Write `mac-results/guard-39ab65a2-64gb/handoff.md`, at most 20 lines:
   - the per-case results from `summary.txt`, and the script exit status;
   - the exact guard message, as printed in c2;
   - anything unexpected.
4. Commit only the results folder, plus a one-line `STATUS.md` update, to `coord/2310`,
   and push. Don't push to the feature branch, and don't post on GitHub.

A FAIL is a result. Report it; don't change code or retry with different settings.
