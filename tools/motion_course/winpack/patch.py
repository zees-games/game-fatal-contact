"""The package's own edits to its copy of the game (never the checkout): argv[1] is that copy.
A minimized window that takes neither focus nor the mouse, and a Windows entry for gs-sim. Each edit must apply."""
import pathlib
import re
import sys

app = pathlib.Path(sys.argv[1])


def edit(rel, pattern, repl):
    path = app / rel
    text, n = re.subn(pattern, repl, path.read_text(), flags=re.M)
    if n != 1:
        sys.exit(f"patch: {rel}: {pattern!r} matched {n} times, wanted 1")
    path.write_text(text)


edit("project.godot", r"^config/project_settings_override=.*\n", "")
edit("project.godot", r"^run/main_scene\.template=.*\n", "")
edit("project.godot", r"^config/custom_user_dir_name=.*$", 'config/custom_user_dir_name="fc-motion-course"')
edit("project.godot", r"\Z(?<=\n)", "\n[display]\n\nwindow/size/mode=1\nwindow/size/no_focus=true\n")
edit("addons/gs_sim/gs_sim.gdextension", r"\Z(?<=\n)",
     'windows.x86_64 = "res://addons/gs_sim/bin/windows-x86_64/gs_sim.dll"\n')
# The menu must not restore or resize the window.
for func in ("_apply_window_mode", "_apply_window_size"):
    edit("addons/gs_menu/runtime/gs_menu_applier.gd", rf"^(func {func}\(.*:)\n", r"\1\n\treturn\n")
# No script may capture or confine the mouse of the person at the machine.
edits = 0
for path in [*app.glob("game/**/*.gd"), *app.glob("addons/**/*.gd")]:
    text, n = re.subn(r"\bInput\.MOUSE_MODE_(CAPTURED|CONFINED_HIDDEN|CONFINED)\b", "Input.MOUSE_MODE_VISIBLE",
                      path.read_text())
    if n:
        path.write_text(text)
        edits += n
if not edits:
    sys.exit("patch: no mouse capture found")
print(f"patch: {edits} mouse capture uses made visible")
