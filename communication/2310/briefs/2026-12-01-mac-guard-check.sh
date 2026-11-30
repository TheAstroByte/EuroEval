#!/bin/bash
# Mac check of the macOS CPU-fallback guard for EuroEval PR #2322, at the commit below.
#
# A plain `euroeval` run on a Mac must refuse to evaluate when vLLM would use its CPU
# platform. This happens with VLLM_PLUGINS=none and with VLLM_TARGET_DEVICE=cpu. A
# normal run must still evaluate on the GPU.
#
# Five cases, each a fresh process under the memory-guard harness, in its own
# directory, so that EuroEval's results file is per case:
#   c1  VLLM_PLUGINS=none,       default errors:  message logged, no result, no scores
#   c2  VLLM_PLUGINS=none,       --raise-errors:  non-zero exit, message shown
#   c3  VLLM_TARGET_DEVICE=cpu,  default errors:  message logged, no result, no scores
#   c4  VLLM_TARGET_DEVICE=cpu,  --raise-errors:  non-zero exit, message shown
#   c5  neither variable,        default errors:  evaluates on the GPU, one sst5 result
#
# It never starts `euroeval-worker` and never contacts the volunteer broker.
# Results go to ../mac-results/guard-<sha8>-<ram>gb/ next to this script.
#
# Usage, from any directory:  bash /path/to/2026-12-01-mac-guard-check.sh
# The only prompts are from `make install` writing `.env`: press Enter at each, or
# pipe empty answers in with:  yes '' | bash /path/to/2026-12-01-mac-guard-check.sh

set -u
SHA="39ab65a29a3ff8b53c8797c2cb9e4566ffb8b33e"
SHORT="${SHA:0:8}"
FORK_URL="https://github.com/TheAstroByte/EuroEval.git"
BRANCH="feat/2310-apple-gpu-worker"
MODEL="Qwen/Qwen3-0.6B#no-thinking"
HERE="$(cd "$(dirname "$0")" && pwd)"

say() { printf '\n== %s ==\n' "$*"; }
fail() { printf '\nSTOPPED: %s\n' "$*"; exit 1; }

# --- 0. Preflight -----------------------------------------------------------------
say "0. Preflight"
[ "$(uname -s)" = "Darwin" ] && [ "$(uname -m)" = "arm64" ] || fail "this is not an Apple Silicon Mac"
RAM_GB=$(( $(sysctl -n hw.memsize) / 1024 / 1024 / 1024 ))
OUT="$HERE/../mac-results/guard-$SHORT-${RAM_GB}gb"
[ -e "$OUT" ] && fail "$OUT already exists; move it away to keep the earlier results"
mkdir -p "$OUT" || fail "cannot create $OUT"
OUT="$(cd "$OUT" && pwd)" || fail "cannot enter $OUT"
case "$OUT" in
  */mac-results/guard-"$SHORT"-*gb) [ -d "$OUT" ] || fail "results folder $OUT is missing" ;;
  *) fail "unexpected results folder '$OUT'" ;;
esac
RUN="$OUT"; export RUN
SRC="$HOME/Developer/worktrees/EuroEval/2310-mac-run-$SHORT"
{
  echo "date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "chip: $(sysctl -n machdep.cpu.brand_string)"
  echo "ram_bytes: $(sysctl -n hw.memsize)"
  echo "macos: $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
  echo "commit: $SHA"
  echo "checkout: $SRC"
} | tee "$OUT/machine.txt"
[ "$(sysctl -n kern.memorystatus_vm_pressure_level)" -lt 2 ] || fail "memory pressure is not normal; quit heavy apps and rerun"
unset VLLM_PLUGINS VLLM_TARGET_DEVICE
export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"

# --- 1. Checkout and install ------------------------------------------------------
say "1. Checkout at $SHORT and make install"
if [ -e "$SRC" ]; then
  [ "$(git -C "$SRC" rev-parse HEAD 2>/dev/null)" = "$SHA" ] || fail "$SRC exists at another commit; remove it and rerun"
  echo "reusing $SRC"
elif git -C "$HOME/Developer/EuroEval" rev-parse --git-dir >/dev/null 2>&1; then
  git -C "$HOME/Developer/EuroEval" fetch --quiet "$FORK_URL" "$BRANCH" || fail "git fetch failed"
  git -C "$HOME/Developer/EuroEval" worktree add --detach "$SRC" "$SHA" || fail "git worktree add failed"
else
  mkdir -p "$(dirname "$SRC")"
  git clone --quiet --branch "$BRANCH" "$FORK_URL" "$SRC" || fail "git clone failed"
  git -C "$SRC" checkout --quiet --detach "$SHA" || fail "commit $SHA is not on $BRANCH"
fi
[ "$(git -C "$SRC" rev-parse HEAD)" = "$SHA" ] || fail "checkout is not at $SHA"
git -C "$SRC" log --oneline -1 | tee "$OUT/commit.txt"
(cd "$SRC" && make install) || fail "make install failed"
uv --project "$SRC" run python -c "import importlib.metadata as m; [print(p, m.version(p)) for p in ('euroeval','vllm','vllm-metal','mlx')]" | tee "$OUT/versions.txt"

cp "$HERE/mac-run-h.py" "$OUT/h.py" || fail "cannot copy the harness"
FAILURES=""
note_failure() { FAILURES="$FAILURES $1"; }

# One case: name, extra environment (or "-"), then euroeval arguments.
# Runs in $OUT/<name>/ so the results file is per case.
run_case() {
  local name="$1" env_kv="$2"; shift 2
  say "2. $name ($env_kv)"
  mkdir -p "$OUT/$name" || { note_failure "$name"; return; }
  (
    cd "$OUT/$name" || exit 1
    if [ "$env_kv" = "-" ]; then
      MAX_RUN_SECONDS=1800 python3 "$OUT/h.py" "$name" uv --project "$SRC" run euroeval "$@"
    else
      env "$env_kv" MAX_RUN_SECONDS=1800 python3 "$OUT/h.py" "$name" uv --project "$SRC" run euroeval "$@"
    fi
  )
}
EE_ARGS="--model $MODEL --dataset sst5 --zero-shot --num-iterations 1 --evaluate-val-split --force --verbose --requires-safetensors"

# --- 2. The four refusal cases ----------------------------------------------------
run_case c1-plugins-none-default VLLM_PLUGINS=none $EE_ARGS
run_case c2-plugins-none-raise VLLM_PLUGINS=none $EE_ARGS --raise-errors
run_case c3-target-cpu-default VLLM_TARGET_DEVICE=cpu $EE_ARGS
run_case c4-target-cpu-raise VLLM_TARGET_DEVICE=cpu $EE_ARGS --raise-errors

# --- 3. The normal GPU case, at the worker's utilisation ---------------------------
uv --project "$SRC" run python "$HERE/mac-run-compute-u.py" > "$OUT/c5.u.json" || fail "could not compute u"
U=$(python3 -c "import json; print(json.load(open('$OUT/c5.u.json'))['u'])") || fail "could not read u"
python3 -c "import sys; sys.exit(0 if 0.05 < $U <= 0.8 else 1)" || fail "u=$U is out of range; quit apps and rerun"
run_case c5-normal-gpu - $EE_ARGS --gpu-memory-utilization "$U"

# --- 4. Judge each case -----------------------------------------------------------
say "4. Summary"
python3 - "$OUT" <<'PY' | tee "$OUT/summary.txt"
import json, sys
from pathlib import Path
out = Path(sys.argv[1])
cases = {
    "c1-plugins-none-default": "refuse-default",
    "c2-plugins-none-raise": "refuse-raise",
    "c3-target-cpu-default": "refuse-default",
    "c4-target-cpu-raise": "refuse-raise",
    "c5-normal-gpu": "gpu",
}
failed = []
for name, kind in cases.items():
    try:
        result = json.loads((out / f"{name}.result.json").read_text())
        log = (out / f"{name}.log").read_text(errors="replace")
    except OSError:
        print(f"{name}: FAIL (no result or log)"); failed.append(name); continue
    results_file = out / name / "euroeval_benchmark_results.jsonl"
    lines = results_file.read_text().strip().splitlines() if results_file.exists() else []
    records = []
    for line in lines:
        try:
            records.append(json.loads(line))
        except ValueError:
            records.append(None)
    message = "platform plugin installed and enabled" in log
    scored = "scores for iteration" in log
    gpu = "MLX device set to: Device(gpu" in log
    stopped = result["stop_reason"]
    if kind == "refuse-default":
        ok = message and not records and not scored and stopped is None
    elif kind == "refuse-raise":
        ok = message and not records and not scored and result["exit"] not in (0, None) and stopped is None
    else:
        ok = (result["exit"] == 0 and stopped is None and gpu and scored and not message
              and len(records) == 1 and isinstance(records[0], dict)
              and '"sst5"' in lines[0])
    print(f"{name}: {'PASS' if ok else 'FAIL'} exit={result['exit']} stop={stopped} "
          f"message={message} results={len(records)} scored={scored} gpu={gpu} "
          f"pressure={result['peak_pressure']} swap_delta_mib={result['swap_delta_mib']:.0f}")
    if not ok:
        failed.append(name)
print("failures: " + (" ".join(failed) if failed else "none"))
sys.exit(1 if failed else 0)
PY
SUMMARY_EXIT=${PIPESTATUS[0]}
say "Done. Results are in $OUT"
[ "$SUMMARY_EXIT" -eq 0 ]
