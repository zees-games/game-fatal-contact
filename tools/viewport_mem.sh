#!/usr/bin/env bash
# tools/viewport_mem.sh [W H]: tools/viewport_mem.gd on a GPU box (gpu.sh); prints the VPMEM lines. It needs no addons, so it runs in a
# one-file project copied to $VPMEM_ROOT/vpmem (default ~/vpmem-root), the script beside it.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=${VPMEM_ROOT:-$HOME/vpmem-root}
mkdir -p "$root/vpmem/tools"
printf 'config_version=5\n[application]\nconfig/name="vpmem"\n[rendering]\nrenderer/rendering_method="forward_plus"\n' > "$root/vpmem/project.godot"
cp "$here/viewport_mem.gd" "$root/vpmem/tools/"
gpu=${GS_GPU_SH:-/home/gamedev/godot/gs-bootstrap/tools/gpu.sh}
GODOT_ROOT=$root GPU_XORG=1 timeout "${VPMEM_TIMEOUT:-600}" bash "$gpu" run vpmem --script res://tools/viewport_mem.gd -- "${1:-1920}" "${2:-1080}" 2>&1 | command grep -E "VPMEM|ERROR|SCRIPT"
