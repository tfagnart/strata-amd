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
py="$here/terminal/.venv/bin/python"
[ -x "\$py" ] && export STRATA_PYTHON="\$py"
exec "$here/terminal/bin/strata" "\$@"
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