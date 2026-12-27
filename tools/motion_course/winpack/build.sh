#!/usr/bin/env bash
# The Windows station package of the motion course, from this checkout (its addons linked, gs-bootstrap):
#   tools/motion_course/winpack/build.sh <out dir>
# Writes <out>/pkg/{project.godot,launch.gd,app.bin}: the three inputs of a station job (launch.gd says how to run it).
# The Windows libraries are the releases .gitignore's "bootstrap-natives:" lines pin. The import runs on
# $WINPACK_HOST (a Linux box with ~/gpu/bin/godot, reached as gamedev), never on this machine.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../../.." && pwd)"
out="$(mkdir -p "${1:?out dir}" && cd "$1" && pwd)"
host="${WINPACK_HOST:-gamedev@staging02.deacon.internal}"
box="gpu/ws/winpack-$(basename "$repo")"
rsh="sudo -u gamedev ssh -o BatchMode=yes"
app="$out/app"
rm -rf "$app" "$out/pkg" "$out/dl"
mkdir -p "$app" "$out/pkg" "$out/dl"

rsync -rLt --exclude=.git --exclude=/.godot --exclude=/screenshots --exclude=/tests --exclude=/docs \
	--exclude=/examples --exclude=/deployment --exclude=/ci --exclude=/maps/imported --exclude=/maps/imported_dm \
	--exclude=/worlds --exclude=/worlds_dm --exclude=/addons/fc_vehicles --exclude=/addons/fc_weapons_ww2 \
	--exclude='*.android.*' --exclude='*.web.*' --exclude='*.wasm' --exclude='*.macos.*' --exclude=__pycache__ \
	"$repo/" "$app/"
git -C "$repo" rev-parse HEAD >"$app/commit.txt"

# native <repo> <release repo> <asset prefix>: the pinned Windows zip, checked against the release's natives.json.
native() {
	local tag dir="$out/dl/$1" zip asset dll
	tag="$(sed -n "s/^# bootstrap-natives: $1 \(v[0-9.]*\).*/\1/p" "$repo/.gitignore")"
	[ -n "$tag" ] || { echo "build: no $1 pin in .gitignore" >&2; return 1; }
	zip="$3-${tag#v}-windows-x86_64.zip"
	mkdir -p "$dir/x"
	for asset in "$zip" natives.json; do
		(cd /tmp && timeout 300 sudo -u core gh release download "$tag" -R "gamespice-platform/$2" -p "$asset" -O -) >"$dir/$asset"
	done
	python3 -I - "$dir/natives.json" "$dir/$zip" <<-'PY'
		import hashlib, json, pathlib, sys
		want = json.load(open(sys.argv[1]))["files"]["windows-x86_64"]["sha256"]
		got = hashlib.sha256(pathlib.Path(sys.argv[2]).read_bytes()).hexdigest()
		sys.exit(0 if want == got else f"build: checksum of {sys.argv[2]}")
	PY
	unzip -q "$dir/$zip" -d "$dir/x"
	while read -r dll; do
		mkdir -p "$app/$(dirname "$dll")"
		cp "$dir/x/$dll" "$app/$dll"
	done < <(cd "$dir/x" && find . -name '*.dll')
	echo "build: $1 $tag windows-x86_64"
}
native gs-sim sim gs_sim
native gs-net net gs_net_native
python3 -I "$here/patch.py" "$app"

# The Linux libraries stay in the package, so the same folder can be run and checked on Linux.
$rsh "$host" "mkdir -p $box"
rsync -rlt --delete -e "$rsh" "$app/" "$host:$box/"
$rsh "$host" "cd $box && heavy -- timeout 900 ~/gpu/bin/godot --headless --import --path . >import.log 2>&1; rc=\$?; echo \"build: import exit \$rc, script errors \$(grep -cE 'SCRIPT ERROR|Parse Error' import.log)\"; grep -E 'SCRIPT ERROR|Parse Error' -A1 import.log | head -20; exit \$rc"
rsync -rlt -e "$rsh" --exclude=/editor --exclude=/shader_cache "$host:$box/.godot/" "$app/.godot/"

cp "$here/launcher.project" "$out/pkg/project.godot"
cp "$here/launch.gd" "$out/pkg/launch.gd"
python3 -I "$here/pack.py" "$app" "$out/pkg/app.bin"
