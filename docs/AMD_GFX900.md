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

## Known limits

- wave64 only, and the batched kernels above are off: throughput stays below the wave32 cards.
- one gfx900 card per build; any other arch in the list is refused.
- the local engine package is unsigned (`"signature": null`): it is chosen on this PC only.
- context, KV quantization and VRAM reserve are per-model setup choices, not port defaults.