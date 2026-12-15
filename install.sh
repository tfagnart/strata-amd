#!/bin/sh
# Strata AMD — one-command install from a clone of this fork.
#
# Experimental AMD port (wave64 cards the signed feed does not cover, e.g. Vega 10 / gfx900):
# venv, ROCm wheels, the engine compiled locally, the model (default: the GSQ-RCO-IQ3_XXS GGUF,
# downloaded from Hugging Face — the build tested end to end on a Vega 10), then a `strata`
# command in ~/.local/bin so `strata launch` opens the TUI. Nothing starts: run `strata
# launch` when you want the model.
#
# Every setup.sh argument passes through; --model overrides the default pick:
#   ./install.sh --model GSQ-RCO-IQ2_S          # smaller build, for tight VRAM
#   ./install.sh --gguf-dir /path/to/your.gguf  # your own GGUF files
set -eu
cd "$(dirname "$0")"
here=$PWD

model_arg=""
case " $* " in *" --model "*) ;; *) model_arg="--model GSQ-RCO-IQ3_XXS" ;; esac

echo "Strata AMD: setting up (venv, ROCm wheels, local engine build, model) ..."
STRATA_EXPERIMENTAL_GFX900=1 ./setup.sh --yes --backend hip --build --family qwen4-35b-a3b $model_arg --no-start "$@"

# `strata` on PATH: a wrapper for this checkout (the gate + the venv's python). It replaces the
# link the official installer made — that terminal alone has no engine for these cards.
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/strata" <<EOF
#!/bin/sh
# Strata AMD port — this checkout: $here/terminal
export STRATA_EXPERIMENTAL_GFX900=1
here="$here/terminal"
py="\$here/.venv/bin/python"
[ -x "\$py" ] && export STRATA_PYTHON="\$py"
# The engine links ROCm by name (no RPATH): its libs live in the venv's wheels, and the
# TUI's launch does not put them on the loader path. Do it here, for every child process.
libs=""
for d in "\$here"/.venv/lib/python3*/site-packages/_rocm_sdk_devel/lib \\
         "\$here"/.venv/lib/python3*/site-packages/_rocm_sdk_libraries_gfx900/lib; do
  [ -d "\$d" ] && libs="\$libs\${libs:+:}\$d"
done
[ -n "\$libs" ] && export LD_LIBRARY_PATH="\$libs\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
# Engine switches measured on this card (65k-token prompt, docs/AMD_GFX900.md): the four GDN kernel
# switches are +3.7% prompt.  They are opt-in because this engine is not run-to-run deterministic on
# Vega 10 (two identical runs already differ), so their effect on the output cannot be pinned here.
# STRATA_GFX900_TUNING=1 turns the block on; a value you set yourself always wins.
if [ "\${STRATA_GFX900_TUNING:-0}" = 1 ]; then
  export STRATA_GDN_HEAD="\${STRATA_GDN_HEAD:-1}"
  export STRATA_GDN_PP="\${STRATA_GDN_PP:-2}"
  export STRATA_GDN_CONVL2="\${STRATA_GDN_CONVL2:-1}"
  export STRATA_GDN_NOY="\${STRATA_GDN_NOY:-1}"
fi
exec "\$here/bin/strata" "\$@"
EOF
chmod 755 "$HOME/.local/bin/strata"

# ~/.local/bin is on the PATH of login shells (~/.profile) but not of ssh sessions: add it to
# ~/.bashrc too (idempotent).
grep -q "local/bin" "$HOME/.bashrc" 2>/dev/null ||
  echo 'export PATH="$HOME/.local/bin:$PATH"' >> "$HOME/.bashrc"

echo
echo "Installed. Run:  strata launch    (the TUI: guided setup, serve, monitor)"
echo "Check:           strata doctor | strata models list"
case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) echo "This shell: export PATH=\"\$HOME/.local/bin:\$PATH\" (or open a new one)" ;;
esac