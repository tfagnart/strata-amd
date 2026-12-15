# AMD gfx900 (Vega 10) — experimental wave64 port

Unofficial, experimental port that runs Strata on AMD **Vega 10 (gfx900)** cards through the
wave64 HIP compatibility layer Strata already carries for gfx906 (MI50/MI60/Radeon VII).
The signed engine feed holds no gfx900 build, so the engine is compiled locally and installed
as an unsigned local package. Upstream does not support this; opt in with
`STRATA_EXPERIMENTAL_GFX900=1` and expect rough edges.

gfx906-class cards are listed by upstream setup but it does not drive that build; this port
wires the same compat layer for gfx900, the first card the setup actually compiles for.

## What it takes

- Linux x86_64, the kernel `amdgpu` driver, one **gfx900** card (Vega 10, 16 GiB HBM2).
  Mixed-arch setups are refused: the build pins `CMAKE_HIP_ARCHITECTURES=gfx900`.
- ROCm: setup downloads the gfx900 nightly wheels automatically
  (`https://rocm.nightlies.amd.com/v2/gfx900/`, pinned to `7.14.0a20260612`;
  `STRATA_ROCM_VERSION` overrides the pin).
- ~10-20 minutes of compiling, once.

## Setup

One command from a clone of this fork (Linux x86_64):

    git clone https://github.com/tfagnart/strata-amd
    cd strata-amd
    ./install.sh

`install.sh` runs setup with this port's flags (`STRATA_EXPERIMENTAL_GFX900=1`, `--backend hip`,
the local engine build, `--no-start`) and the model family `qwen4-35b-a3b`, default pick
`GSQ-RCO-IQ3_XXS` — the build tested end to end on a Vega 10, downloaded from Hugging Face
(ISTA-DASLab's repo, ~15 GB). Then it puts a `strata` command in `~/.local/bin` — a wrapper for
this checkout (the gate + the venv's python) — so `strata launch` opens the TUI. Every setup.sh
argument passes through; `--model` overrides the default pick:

    ./install.sh --model GSQ-RCO-IQ2_S                  # smaller build, for tight VRAM
    ./install.sh --gguf-dir /path/to/model ...          # your own GGUF files

The manual equivalent (what install.sh runs; works from any tree with this port applied, e.g. a
`68d642db5` checkout with the patch):

    STRATA_EXPERIMENTAL_GFX900=1 ./setup.sh --yes --backend hip --build \
      --family qwen4-35b-a3b [--model ... --gguf-dir ...] --context 8192 --vision no --no-start

What happens:

- `terminal/setup.py` names the card "AMD Vega 10 (gfx900, experimental)" and refuses it
  without `STRATA_EXPERIMENTAL_GFX900=1` (`gfx900_opt_in`, `amd_problem`).
- The engine builds in `build-gfx900` (Flash-Next shape) or `build-gfx900-q4lite`
  (`STRATA_GEOMETRY=q4_lite`, the Qwen4-35B-A3B shape) with `-DSTRATA_HIP_GFX900=ON`.
- `install_local_shape_engine()` installs the binary as an unsigned local shape package
  (`<components>/shapes/<shape>/engine/<version>-linux-x86_64-hip/`) and pins it, so
  `strata launch` finds it although the signed feed has no gfx900 build.

## Launch

After `./install.sh` (which put `strata` on PATH):

    strata launch        # the TUI: guided setup, serve, monitor

Without the wrapper (from the repo root):

    STRATA_EXPERIMENTAL_GFX900=1 STRATA_PYTHON=terminal/.venv/bin/python terminal/bin/strata launch

The engine links ROCm by name (no RPATH), and its libraries come from the venv's ROCm
wheels, so the wrapper also puts them on `LD_LIBRARY_PATH` — without that, a launch from the
TUI fails with `libhipblas.so.3: cannot open shared object file` (setup's own start sets them;
`strata launch` does not). If you launch outside the wrapper, export them yourself:

    export LD_LIBRARY_PATH="terminal/.venv/lib/python3.13/site-packages/_rocm_sdk_devel/lib:terminal/.venv/lib/python3.13/site-packages/_rocm_sdk_libraries_gfx900/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

or the server directly:

    STRATA_EXPERIMENTAL_GFX900=1 .venv/bin/python serve/server.py \
      --engine strata --config <model>.json --port 8080

The first-launch TUI flow works as usual: the shape engine is installed and pinned like any
other, so the Tuning and launch steps need no gfx900-specific code. Tested end to end on a
Vega 10 (Debian, kernel amdgpu) with Qwen4-35B-A3B GSQ-RCO-IQ3_XXS: engine 0.1.79, int8 KV,
context raised from 8192 to 131072 after the first launch.

One profile change is worth making by hand: raise the prompt chunk from `--prefill 4096` to
`--prefill 8192` in the model's launch profile (`~/.local/state/strata/launch/*.json`, the args
list). On Vega 10 that is +18 % prompt speed at 65k tokens (446 → 529 tok/s); 16384 adds nothing
and eats the last of the VRAM. The engine reads it at start, so a restart is enough.

## What the port changes

Engine (compiled as HIP through the CUDA spelling):

- `engine/CMakeLists.txt` — `STRATA_HIP_GFX900` option; reuses the gfx906 wave64 compat layer,
  mutually exclusive with `STRATA_ENABLE_HIP`.
- `engine/cmake/backends/hip.cmake` — force-includes the `cuda_runtime.h` shim into every HIP
  source (fixes `__forceinline__`/`uint32_t` failures against `<format>`); passes the compiled
  archs to the runtime device check as `STRATA_HIP_ARCHS`.
- `engine/include/strata/platform/hip_compat/strata_hip.h` — `#undef __noinline__` (collision
  with libstdc++), ~60 further cuda→hip mappings (memory, graphs, launch attributes, streams,
  P2P, profiler, occupancy), `strata_dp4a` fixed to CUDA's modulo-2^32 wrap.
- `engine/src/core/device.cu` — wave64 accepted where wave32 was required; arch reporting and
  error messages in compat mode.
- `engine/src/core/session.cpp`, `engine/src/core/verify.cpp` — batched GDN/QSA/KV-append
  paths disabled under `STRATA_HIP_GFX906` (unbatched fallback).
- `engine/cmake/strata_gpu_engine.cmake` — `strata-device` links `strata_kernels_cpu`.

Setup (`terminal/setup.py`):

- gfx900 ROCm index + version pin, card added to `AMD_ARCHS`, `gfx900_opt_in()` gate.
- `build_engine_hip()` uses its own build folder and flags for the wave64 port.
- `build_q4lite_engine()` compiles the q4_lite geometry; `install_local_shape_engine()`
  installs and pins it; `shape_engine_step()` wires both for gfx900.

## Measured switches (Vega 10)

The engine carries no `arch_default_env` table for gfx900, and this build's
`apply_arch_defaults()` is called by the tests only, so switches can only be set from the
environment. The wrapper (`install.sh`) sets the one block that won, behind
`STRATA_GFX900_TUNING=1`, and a value you export yourself always wins.

**Why opt-in.** This engine is not run-to-run deterministic on Vega 10: the same prompt, greedy,
twice, with the same switches, already gives two different answers (`… a clear,` / `… a clean,`)
— the adaptive expert tier computes the same expert on the CPU in one run and on the GPU in the
next, which rounds differently. A bitwise A/B of a switch is therefore not possible here, and a
+3.7 % prompt gain is not worth shipping on by default without one.

Measurements: Ryzen 5 5600X, 31 GB RAM, RX Vega 56 (gfx900, 8 GB, 222 W cap), engine
`0.1.79-linux-x86_64-hip`, pack `gsq-rco-iq3_xxs`, the Citron protocol (frozen 65,024-token
prompts, greedy, thinking off, 256 tokens, unique nonce per run so the prefix cache cannot help).
Prompt speed is the engine's own count (`strata serve: prompt N tokens = ... read in`), 2 runs per
config, one variable at a time, median:

| change | prompt tok/s | vs default |
|---|---:|---:|
| default profile (`--prefill 4096`) | 446 | — |
| `--prefill 8192` | 529 | **+18.4 %** |
| `--prefill 16384` | 533 | +0.8 % over 8192 (plateau) |
| `--prefill 8192` + GDN block below | 548 | **+3.7 %** over 8192 (opt-in) |
| + `STRATA_QSA_PA_V3=1` | 550 | +0.3 % (neutral) |
| + `STRATA_HC_PERSIST=1` | 550 | +0.3 % (neutral) |
| + `STRATA_GDN_CHUNKED=1` | 545 | −0.7 % |
| + `STRATA_QSA_ATTN_BATCH64=1` | 543 | −1.0 % |
| + `STRATA_SCORES_THREAD=1` | 542 | −1.1 % |
| + `STRATA_QSA_LSA_SCAN=1` | 542 | −1.1 % |
| + `STRATA_HIP_PROMPT_F16=1` | 479 | **−12 %** (two runs, 482 / 477) |

The GDN block (each switch is exact in upstream's gfx1151 table; `STRATA_GFX900_TUNING=1`):

```sh
STRATA_GDN_HEAD=1 STRATA_GDN_PP=2 STRATA_GDN_CONVL2=1 STRATA_GDN_NOY=1
```

Decode (4k prompt, 4 runs of 256 greedy tokens, median): 53.0 tok/s with the profile as shipped;
`--spec 3` 53.8, `--spec 4` 51.2, `STRATA_SH_STREAM=1` 52.4, `STRATA_ADAPT_FETCH=1` 53.1 — every
decode switch tried is inside the ±3 % run-to-run spread, so none is set.

Where a 65,040-token prompt's 123 s of GPU time goes (`STRATA_PREFILL_TIMING=1`): MoE GEMMs
(gate/up + down + dequant) 29.8 %, QSA attention + select 23.0 %, GDN 20.9 %, hyper-connections
16.1 %, QSA projections 4.0 %. Copies of experts over PCIe cost 0.2 % and the host's grouping
0.1 %: the prompt path is compute-bound, which is why the chunk width and the GDN kernels are the
two levers that worked.

Outside the engine, sampled every 250 ms during the same request: the GPU sits at 99 % busy,
225 W (the card's 222 W cap) and 99 °C junction during the prompt, 123 W during decode; the CPU
(12 threads) at 17.6 % during the prompt and 58.4 % during decode; 0 bytes read from disk and
0.02 GiB of GTT (the model stays in page cache); VRAM 7.6 of 8.0 GiB.

What cannot be used here, and why: `STRATA_PF_FUSED`, `STRATA_HIP_WMMA`, `STRATA_SELECT_WMMA`,
`STRATA_HC_Q8` need matrix cores (gfx11/gfx12); `STRATA_DP4A` and the native int8 MMQ path need
Vega 20's `V_DOT4` (gfx906) — Vega 10 has neither, so the prompt experts stay on dequant + BLAS.

### DFlash2 on Vega 10

The HIP 0.1.79 engine can run the RadixArk Qwen4-35B-A3B DFlash2 checkpoint
with Q4_0 weights and a Q4_0 selector. This was tested with the
GSQ-RCO-IQ3_XXS GGUF route. The Terminal's Qwen4 DFlash2 selection does not
offer HIP. For a manual trial, prepare the pinned pack from the `terminal/`
directory, passing the model data folder and the installed HIP engine path:

```sh
.venv/bin/python -B -c 'import sys; from strata_control.drafting_fetch import ensure_qwen4; print(ensure_qwen4(sys.argv[1], engine=sys.argv[2]))' \
  "$model_data_dir" "$installed_engine"
```

In a copy of the model's run config, set `drafting` to `manual`, remove
`qwen4_mtp`, and leave `qwen4_mtp_mode` at `auto`. Remove any inherited
`--mtp` flags, replace the `--spec` value with `6`, and add:

```text
--draft dflash2 --draft-model <qwen4-35b-a3b-dflash2.q4_0-selq4.pack>
--draft-tap block-input --draft-fallback none
--mtp-draft-vocab <mtp-rt-blk40/draft_vocab.bin> --draft-conf 0.35
```

Check the engine log for `selector codebooks: Q4_0 rows` and
`no MTP layer is loaded`. The engine reports up to eight verifier rows with
prompt lookup enabled; the DFlash2 window is still capped by `--spec 6`.

On the RX Vega 56 (8 GiB, 222 W cap) and Ryzen 5 5600X above, two
65k-token English runs per drafter used the same installed binary, the
same 8,192-token prefill chunk, and 256 greedy output tokens per run.
The HTTP timings include tokenization and streaming overhead:

| Median | MTP, spec 3 | DFlash2, spec 6 / conf 0.35 |
|---|---:|---:|
| Prefill (tok/s) | 543.34 | 543.05 |
| Decode (tok/s) | 42.80 | 37.69 |
| Peak VRAM (GiB) | 7.45 | 7.31 |
| Peak engine RSS (GiB) | 16.43 | 16.39 |
| Engine CPU cores, prefill / decode | 1.99 / 7.01 | 1.99 / 7.01 |
| Expert cache slots | 3,298 | 3,411 |

DFlash2 used about 148 MiB less VRAM, but decoded **11.9% slower**.
It committed 2.00 tokens per verify window against MTP's 1.88, while a
window took 53.16 ms against 43.91 ms. Both verification and drafting
cost more per window. Keep MTP for this profile. These runs do not
establish output identity or performance on code prompts.

## Known limits

- wave64 only, and the batched kernels above are off: throughput stays below the wave32 cards.
- one gfx900 card per build; any other arch in the list is refused.
- the local engine package is unsigned (`"signature": null`): it is chosen on this PC only.
- context, KV quantization and VRAM reserve are per-model setup choices, not port defaults.
