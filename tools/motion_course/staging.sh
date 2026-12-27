#!/usr/bin/env bash
# live.sh on a GPU box from a worktree, with the run directory brought back.
#   sudo -n -u gamedev env GPU_BOX=staging bash tools/motion_course/staging.sh NAME [live.gd args]
# The result is left in /tmp/fc-motion/NAME on this machine (copy it somewhere durable).
# gpu.sh only returns PNGs and --pull directories at the same absolute path on both ends, hence /tmp.
# A shot shares the box with the suites, and a loaded CPU drops the client to a few fps. To measure, take the box alone:
#   ... env GPU_BOX=staging MOTION_EXCL=1 bash tools/motion_course/staging.sh "NAME [args]" ["NAME [args]" ...]
# runs each spec in one gpu.sh exec hold, on the copy the last shot (same commit) left there.
# --weapons takes ~25 min (12 capturing, the rest encoding ~750 clips): MOTION_SPEC_TIMEOUT caps one spec.
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
gpu="${GPU_SH:-/home/gamedev/godot/gs-bootstrap/tools/gpu.sh}"
if [ "${MOTION_EXCL:-}" = 1 ]; then
	[ $# -gt 0 ] || { echo "no run specs" >&2; exit 2; }
	commit="$(git -c safe.directory="$root" -C "$root" rev-parse --short HEAD)"
	remote="cd \$HOME/gpu/shot/$(basename "$root") || exit 3
export PATH=\$HOME/gpu/shot-shim:\$PATH SHOT_GPU_INDEX=0 MOTION_ON_BOX=1 MOTION_COMMIT=$commit MOTION_TIMEOUT=${MOTION_TIMEOUT:-900}
rc=0; names=()
for spec in $(printf '%q ' "$@"); do
	timeout ${MOTION_SPEC_TIMEOUT:-2700} bash tools/motion_course/staging.sh \$spec >&2 || rc=1
	names+=(\${spec%% *})
done
tar -C /tmp/fc-motion -cf - \${names[@]}; exit \$rc"
	mkdir -p /tmp/fc-motion
	for spec in "$@"; do rm -rf "/tmp/fc-motion/${spec%% *}"; done
	GPU_TIMEOUT=${GPU_TIMEOUT:-5400} timeout 7200 "$gpu" exec bash -c "$remote" | tar -C /tmp/fc-motion -xf -
	exit
fi
name="${1:?run name}"; shift
pull="/tmp/fc-motion/$name"
if [ "${MOTION_ON_BOX:-}" = 1 ]; then
	cd "$root" || exit 3
	bash tools/motion_course/live.sh --run "$name" "$@"; rc=$?
	rm -rf "$pull"; mkdir -p "$pull"
	cp -r "screenshots/motion_course/$name/." "$pull/"
	exit "$rc"
fi
commit="$(git -c safe.directory="$root" -C "$root" rev-parse --short HEAD)"
rm -rf "$pull"; mkdir -p "$pull"
WT_ROOT="$(dirname "$root")" SHOT_DIR="$root" timeout 3500 "$gpu" shot --timeout "${MOTION_SHOT_TIMEOUT:-1500}" --pull "$pull" "$(basename "$root")" \
	env MOTION_ON_BOX=1 MOTION_COMMIT="$commit" MOTION_TIMEOUT="${MOTION_TIMEOUT:-900}" xvfb-run bash tools/motion_course/staging.sh "$name" "$@"
