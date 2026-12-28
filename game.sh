#!/usr/bin/env bash
#
# game.sh -- play, host and test this game with one command each.
#
#   ./game.sh                      play it offline, in a window
#   ./game.sh play [-- ARGS]       the same; ARGS go to the game
#   ./game.sh online               run a local server plus the browser client, print the link
#   ./game.sh online down          stop it again
#   ./game.sh server               run a local dedicated server only (Ctrl+C stops it)
#   ./game.sh server check         start the server, load the game, stop; exit 0 if it worked
#   ./game.sh server -- ARGS       ARGS go to gs-server-deploy's ./server (e.g. -- --port 7000)
#   ./game.sh test                 parse every script, then run every test suite
#   ./game.sh test NAME...         run only these suites (e.g. ./game.sh test headless_net)
#   ./game.sh test NAME -- ARGS    pass ARGS to the suite (e.g. test headless_maps -- --map=ID)
#   ./game.sh defs [--check]       write deployment/achievement-defs.json and leaderboard-defs.json (the site's import files)
#   ./game.sh soak [MAP] [MIN]     bot soak on tools/soak.tscn (report in .godot/test-logs/soak-MAP.json)
#   ./game.sh suites               list the test suites
#   ./game.sh visual [--update] [MAP...]  compare map frames to tests/golden (tools/visual_check.sh)
#   ./game.sh perf [--update] [--post]  frame-time budget on the GPU box vs tests/perf_budget.json
#   ./game.sh netchaos [ARGS]      real server and clients under tc netem loss, jitter, blackout
#   ./game.sh shot [ARGS]          save a screenshot to screenshots/ (tools/shot.sh or tools/screenshot.sh)
#
# Options (before the command):
#   --godot PATH     the Godot 4.7 binary to use (default: $GODOT, then godot on PATH)
#   --timeout SEC    the longest one test suite may run (default 900)
#   --no-parse       skip the parse pass in `test`
#
# `online` and `server` use gs-server-deploy, found next to this repository (or at
# GS_SERVER_DEPLOY). gs-bootstrap puts it there. Both rebuild this game's pack first, so
# what you play is what is on disk now.
#
# The same script is in every game repository; only the settings below differ. It is
# GENERATED from gs-game-template/tools/game.sh.in and this repository's game.conf by
# gs-game-template/tools/gen-game-sh.py: edit those, never this file (the generator's
# --check mode fails when they disagree).

# --- This game ------------------------------------------------------------------
# PACK is the game's id in gs-server-deploy (empty if it has no server), EXTRA_PACKS
# are other packs it needs as id:repository pairs, and SUITES are the scenes in
# examples/ that test it.
GAME_NAME="Fatal Contact"
PACK="fatalcontact"
EXTRA_PACKS=""
# headless_lossy plays real ENet through real loss. It was left out while it failed about
# one run in four; since 2026-10-09 it passed 20 of 20 (see docs/testing.md "headless_lossy").
SUITES="headless_config headless_retier headless_loadout_persist headless_loadout_open headless_workbench headless_mapcfg headless_rotation_profile headless_launch_commands headless_console_names headless_map_path headless_match headless_bots headless_bot_hitreg headless_hitreg_ping headless_hitreg_scope headless_hitreg_hosted headless_hitreg_hosted_gd headless_hitreg_dedicated headless_roster_order headless_hitreg_kill_race headless_hitreg_chaos headless_hitreg_far headless_hitreg_crowd headless_figure_fit headless_figure_reload headless_skins headless_roles headless_weapon_packs headless_net headless_net_rounding headless_presentation headless_stack headless_admin headless_imported headless_dm_maps headless_lightmaps headless_every_map headless_solo_lazy_packs headless_ladders headless_delivered headless_workshop dedicated headless_lossy headless_latency headless_feel headless_reload headless_combatfeel headless_sprint headless_sprint_net headless_moves_net headless_recoil headless_ballistics headless_grenades headless_grenade_cook headless_rockets headless_drop_visuals headless_weapondrop headless_weapondrop_rest headless_weapondrop_settle headless_weapondrop_depth headless_weapondrop_hitch headless_shotfx_hitch headless_shot_nodes headless_stats_hitch headless_weapondrop_death headless_pickup_modes headless_map_modes headless_spawn_routes headless_map_gates_hosted headless_map_gates_dedicated headless_teammenu headless_specflow headless_firemode headless_net_attach headless_emote_joiner headless_attach_all headless_mapuse headless_map_bombs headless_jailrelease headless_mover_collision headless_jail_clock headless_killcam headless_killcam_crowd headless_wallsize headless_bottricks headless_bot_loadouts headless_bot_trigger headless_bot_arms headless_bot_styles headless_bot_ladders headless_nav_big_map headless_bot_spawn headless_bot_seek headless_aim headless_aimlocal headless_viewarms headless_viewarms_swap headless_knife_swing headless_arms_fallback headless_sprite_view_slain headless_view_roll headless_bot_visible headless_botcap headless_tickrate headless_tickbudget headless_websnap headless_fc16 headless_lone_spawn headless_team_capable headless_spawn_spread headless_spawn_quality headless_team_spawn headless_spawn_modes headless_corpsewall headless_glass headless_glass_net headless_map_props headless_touch headless_demo_stats headless_ride_pilot headless_surf_ahead headless_ctf headless_ctf_botsim headless_cp_orange headless_map_regen headless_control_point headless_sky_marks headless_netaoi headless_botthreads headless_bot_pull headless_remote_lod headless_respawn_glide headless_present_native headless_profiler_context headless_sim_host headless_sim_match_end headless_solo_edit headless_hosted_view headless_hosted_reticle headless_slide headless_wall_view headless_mouse_focus headless_shift_stuck headless_loadout_guard headless_input_reach headless_local_maps headless_mapdrop headless_app_points headless_avatar_library headless_knife_respawn headless_radar_parity headless_weapon_idle_batch headless_mechanics_native_parity headless_net_carry headless_netpull_batch_parity headless_native_snapshot_parity headless_anim_review_solid headless_web_early_groups headless_native_shots headless_native_tick_coverage headless_vram_flat headless_activity_stride headless_post_head_parity headless_roster_turn_parity headless_post_outcome_parity headless_vitals_parity headless_settled_parity headless_weapon_clock_parity headless_sb_begin_parity headless_world_hold_parity headless_snapshot_groups_parity headless_motor_mirror headless_gpu_mem_wiring headless_spawn_audit headless_map_world_edit headless_jump_body headless_bot_state headless_character_checks headless_map_culling headless_drops_parity headless_shot_stats_parity headless_view_roster_parity headless_state_copies_parity headless_native_fire_parity headless_side_loops_parity headless_horde_parity headless_walk_views_parity headless_rust_tick_parity headless_client_rows_parity headless_client_switch_parity headless_glove_skin headless_spawn_hands headless_respawn_delay headless_vehicles headless_vehicles_dedicated headless_vehicle_people headless_hosted_weather"

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT" || exit 1

GODOT="${GODOT:-godot}"
TIMEOUT=900
PARSE=1
# A suite that legitimately needs at least this long, as name=seconds; a larger
# --timeout still wins.
MIN_TIMEOUTS="headless_hitreg_scope=2400 headless_every_map=2400 headless_cdn_maps=2400 headless_imported=3000 headless_bots=2400 headless_hitreg_far=2400 headless_hitreg_hosted=1200 headless_hitreg_hosted_gd=1200 headless_hitreg_dedicated=1200 headless_vehicles_dedicated=1200 headless_hitreg_slow=1200 headless_ctf_botsim=1200 headless_spawn_routes=2400 headless_map_gates_hosted=1200 headless_map_gates_dedicated=1200"
# A suite too long for one run, as name=shard,shard,...: `test NAME` plays each shard as its own
# `examples/NAME.tscn -- --shard SHARD` (up to $SHARD_JOBS at once, default 4) and then runs the
# suite once more as `-- --merge LOG...` over the shards' logs, which holds the whole-run checks.
# `test NAME.SHARD` plays one shard; `test NAME.merge` only the merge over logs already in .godot/test-logs.
# `suites --shards` lists the shards instead of the suite (`hv shard` runs them as separate jobs, then NAME.merge).
SUITE_SHARDS="headless_bots=easy,medium,hard,nightmare headless_imported=rest,maps0,maps1,maps2,maps3 headless_hitbox=stand_still,stand_strafe,crouch_still,crouch_strafe headless_viewarms=w0,w1,w2,w3 headless_bot_hitreg=direct,brain,crowd headless_lossy=windows,moves,rest headless_attach_all=w0,w1 headless_hitreg_far=clean,jitter,lossy,rest headless_spawn_routes=m0,m1,m2,m3,m4,m5,m6,m7"
# A suite whose frames are stepped at a fixed rate instead of on the wall clock, as
# name=frames-per-second (the engine's --fixed-fps): what it measures between a frame and
# a tick is then the same on an idle box and a starved one.
FIXED_FPS="headless_aimlocal=132 headless_knife_swing=60 headless_figure_fit=60"
RED=$'\033[31m'; GRN=$'\033[32m'; YLW=$'\033[33m'; OFF=$'\033[0m'
CR=$'\r\033[K'
[ -t 1 ] || { RED=""; GRN=""; YLW=""; OFF=""; CR=""; }

die() { printf '%s%s%s\n' "$RED" "$1" "$OFF" >&2; exit "${2:-1}"; }
usage() { sed -n '3,/^#   --no-parse/p' "$ROOT/$(basename "${BASH_SOURCE[0]}")" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case "$1" in
        --godot) GODOT="${2:?--godot needs a path}"; shift 2 ;;
        --godot=*) GODOT="${1#*=}"; shift ;;
        --timeout) TIMEOUT="${2:?--timeout needs seconds}"; shift 2 ;;
        --timeout=*) TIMEOUT="${1#*=}"; shift ;;
        --no-parse) PARSE=0; shift ;;
        -h|--help|help) usage; exit 0 ;;
        *) break ;;
    esac
done

command -v "$GODOT" >/dev/null 2>&1 || die "Godot not found: '$GODOT'. Install Godot 4.7 or pass --godot PATH." 2

cmd="${1:-play}"
[ $# -gt 0 ] && shift

# The addons are links that gs-bootstrap makes. Without them nothing parses, and the
# errors read like a broken game rather than a missing step.
check_addons() {
    local missing=""
    while read -r name; do
        [ -e "addons/$name/plugin.cfg" ] || [ -d "addons/$name" ] || missing="$missing $name"
    done < <(awk '/^# bootstrap-optional/{o=1; next} !o && /^\/addons\/[^\/]+\/?$/{sub("^/addons/",""); sub("/$",""); print} {o=0}' .gitignore 2>/dev/null)
    [ -z "$missing" ] || die "Missing addons:$missing
Run gs-bootstrap first: https://github.com/gamespice-platform/bootstrap" 2
    # Content links (maps, world): without them the suites run on an empty level set. A git
    # worktree gets them from tools/link_worktree.sh.
    local path src gone=""
    while IFS=$'\t' read -r path src; do
        [ -n "$path" ] && [ ! -e "${path#/}" ] && gone="$gone ${path#/} (from $src)"
    done < <(awk '/^# bootstrap-link: /{src=$3; next} src!="" && /^\//{print $0 "\t" src} {src=""}' .gitignore 2>/dev/null)
    [ -z "$gone" ] || die "Content not linked:$gone
Run gs-bootstrap, or in a git worktree: tools/link_worktree.sh <main checkout>" 2
    # A shared addon checkout with local commits that is also behind origin/main parses stale code (and the sync cron will
    # not discard the commits): fail here with the cause, not later on a missing member.
    local chk="$ROOT/../gs-bootstrap/tools/check_shared_checkouts.sh" gsg
    # a git worktree sits elsewhere: find gs-bootstrap beside the checkout that addons/gs_game links to
    [ -x "$chk" ] || { gsg="$(readlink -f addons/gs_game 2>/dev/null)" && chk="${gsg%/gs-game/*}/gs-bootstrap/tools/check_shared_checkouts.sh"; }
    [ ! -x "$chk" ] || "$chk" "$ROOT" || die "A shared checkout under addons/ has diverged from origin/main (see above)." 2
    # World bins that do not match their manifests make the game log "its legacy meshes are drawn" and every suite and bench
    # then measures that fallback (2026-12-16: 100 of 133 maps). A warning here (the CDN packs are still the Dec-2 bins, so a box
    # cannot always fetch the fix); GS_STRICT_WORLDS=1 makes it fatal, and tools/perf.sh always refuses.
    local wchk="${chk%/*}/check_world_bins.py"
    if [ -f "$wchk" ]; then
        if [ "${GS_STRICT_WORLDS:-}" = 1 ]; then python3 "$wchk" "$ROOT" || die "World bins do not match their manifests (see above)." 2
        else GS_ALLOW_STALE_WORLDS=1 python3 "$wchk" "$ROOT" || true; fi
    fi
}

deploy_dir() {
    local dir="${GS_SERVER_DEPLOY:-$ROOT/../gs-server-deploy}"
    [ -x "$dir/server" ] || die "gs-server-deploy not found at $dir (run its ./setup.sh, or set GS_SERVER_DEPLOY)." 2
    (cd "$dir" && pwd)
}

# Rebuild this game's pack, and the packs it needs, from the checkouts on disk.
pack_all() {
    [ -n "$PACK" ] || die "$GAME_NAME has no server pack." 2
    local deploy repo id pair
    deploy="$(deploy_dir)"
    for pair in $EXTRA_PACKS; do
        id="${pair%%:*}"; repo="${pair#*:}"
        echo "packing $id"
        (cd "$deploy" && ./server pack "$id" --source "$ROOT/../$repo") >/dev/null || die "could not pack $id"
    done
    "$GODOT" --headless --path . --import >/dev/null 2>&1
    echo "packing $PACK"
    (cd "$deploy" && ./server pack "$PACK" --source "$ROOT") >/dev/null || die "could not pack $PACK"
}

run_suite() {
    # NAME is a suite, or SUITE.SHARD; ARGS (after NAME) go to the scene as user args.
    local scene="$1" base="${1%%.*}"
    shift
    local extra=("$@") _s
    case "$scene" in
        *.merge) extra=(--merge $(for _s in $(shards_of "$base"); do printf '.godot/test-logs/%s.%s.log ' "$base" "$_s"; done) "$@") ;;
        *.*) extra=(--shard "${scene#*.}" "$@") ;;
    esac; extra=(${SUITE_ARGS[@]+"${SUITE_ARGS[@]}"} ${extra[@]+"${extra[@]}"})
    local log out status summary
    [ -f "examples/$base.tscn" ] || { printf '  %s??%s   %s: no examples/%s.tscn\n' "$YLW" "$OFF" "$scene" "$base"; return 1; }
    mkdir -p .godot/test-logs
    log=".godot/test-logs/$scene.log"
    [ -t 1 ] && printf '  ..   %s' "$scene"
    local limit="$TIMEOUT" mkv
    for mkv in $MIN_TIMEOUTS; do
        [ "${mkv%%=*}" = "$base" ] && [ "$limit" -lt "${mkv#*=}" ] && limit="${mkv#*=}"
    done
    local fixed=()
    for mkv in $FIXED_FPS; do
        [ "${mkv%%=*}" = "$base" ] && fixed=(--fixed-fps "${mkv#*=}")
    done
    timeout "$limit" "$GODOT" --headless --path . ${fixed[@]+"${fixed[@]}"} "res://examples/$base.tscn" ${extra[@]+-- "${extra[@]}"} >"$log" 2>&1
    status=$?
    summary="$(grep -Eo '[0-9]+ (passed|checks), [0-9]+ failed' "$log" | tail -1)"
    # Section accounting: "N sections entered, M finished" from GSGameCheckSuite._report_sections.
    local acct entered finished
    acct="$(grep -Eo '^[0-9]+ sections entered, [0-9]+ finished' "$log" | tail -1)"
    if [ -n "$acct" ]; then
        entered="${acct%% *}"; finished="$(sed -E 's/.*, ([0-9]+) finished/\1/' <<< "$acct")"
        summary="$summary  [$acct]"
    else
        summary="$summary  [no section accounting]"
    fi
    if [ "$status" -eq 124 ]; then
        out="did not finish within ${limit}s"
    elif [ "$status" -ne 0 ]; then
        out="exited $status"
    elif grep -qE 'SCRIPT ERROR|Parse Error|Lambda capture' "$log"; then
        # A script error aborts one test, not the run, so the suite can still exit 0.
        out="script error in the output"
    elif grep -qE 'resources still in use at exit|ObjectDB instances? ((were|was) )?leaked|RID allocations? of type .* (were|was) leaked' "$log"; then
        # Exit 0 and "0 failed" with objects left alive: a suite that does not free what it built.
        out="leaked objects at exit (run the scene with --verbose to name them)"
    elif [ -n "$acct" ] && [ "$entered" != "$finished" ]; then
        out="$((entered - finished)) of $entered sections aborted"
    elif grep -qE '^ERROR: [0-9]+ (of [0-9]+ sections finished|checks ran)' "$log"; then
        out="section or check count does not match the declared total"
    else
        printf '%s  %sok%s   %s  %s\n' "$CR" "$GRN" "$OFF" "$scene" "$summary"
        return 0
    fi
    printf '%s  %sFAIL%s %s: %s  %s\n' "$CR" "$RED" "$OFF" "$scene" "$out" "$summary"
    grep -E 'FAIL|SCRIPT ERROR|Parse Error|ERROR|HITREG_' "$log" | head -40 | sed 's/^/       /'
    printf '       full log: %s\n' "$log"
    return 1
}

PARSE_NOISE='ObjectDB instances?( were| was)? leaked|resources still in use|Pages in use exist at exit|at: (cleanup|clear|~PagedAllocator)|Text-based project'

# Prints each script that does not parse and returns how many. ANY output for a script,
# past the noise above, is a failure: a warning-as-error reads as nothing else.
parse_all() {
    local fails=0 f out tool=addons/gs_core/tools/gs_parse_all.gd
    local scripts
    scripts="$(git ls-files '*.gd' 2>/dev/null || find . -name '*.gd' -not -path './.godot/*' -not -path './addons/*' | sed 's|^\./||')"
    if [ -f "$tool" ] && [ -z "${PARSE_PER_FILE:-}" ]; then
        # One process loads every script: about ten times faster than a start-up per
        # file (66 scripts: 40 s against 4 s), with the same verdicts. The tool prints a
        # "PARSE> res://path" marker before each script, so output still belongs to a
        # file; what comes before the first marker or after PARSE_END belongs to none.
        local list log line cur="" curout="" finished=0
        list="$(mktemp)"; log="$(mktemp)"
        printf '%s\n' "$scripts" > "$list"
        PARSE_LIST="$list" timeout 900 "$GODOT" --headless --path . --script "res://$tool" >"$log" 2>&1
        while IFS= read -r line; do
            case "$line" in
                'PARSE> '*|'PARSE_END')
                    if [ -n "$cur" ] && [ -n "$curout" ]; then
                        printf '  %sFAIL%s %s\n%s\n' "$RED" "$OFF" "$cur" "$curout"
                        fails=$((fails + 1))
                    fi
                    cur=""; curout=""
                    [ "$line" = PARSE_END ] || cur="${line#PARSE> res://}" ;;
                'PARSED '*) finished=1 ;;
                'PARSE_FAIL '*) [ -n "$cur" ] && [ -z "$curout" ] && curout="$line" ;;
                *)  [ -n "$cur" ] || continue
                    printf '%s\n' "$line" | grep -Ev '^(Godot Engine v|$)' | grep -Eivq "$PARSE_NOISE" || continue
                    curout="${curout:+$curout$'\n'}$line" ;;
            esac
        done < "$log"
        # No PARSED line: the tool itself died or timed out, which is a failure, not a pass.
        if [ "$finished" -eq 0 ]; then
            printf '  %sFAIL%s the parse tool did not finish\n' "$RED" "$OFF"
            tail -n 20 "$log"
            fails=$((fails + 1))
        fi
        rm -f "$list" "$log"
        return "$fails"
    fi
    # An older gs-core without the tool: one process per script.
    while read -r f; do
        [ -n "$f" ] || continue
        out="$(timeout 120 "$GODOT" --headless --path . --check-only --script "res://$f" 2>&1 \
            | grep -Ev '^(Godot Engine v|$)' | grep -Eiv "$PARSE_NOISE")"
        if [ -n "$out" ]; then
            printf '  %sFAIL%s %s\n%s\n' "$RED" "$OFF" "$f" "$out"
            fails=$((fails + 1))
        fi
    done <<< "$scripts"
    return "$fails"
}

# The shards of suite $1 (space separated), empty when it is not sharded.
shards_of() {
    local kv
    for kv in $SUITE_SHARDS; do [ "${kv%%=*}" = "$1" ] && { printf '%s' "${kv#*=}" | tr ',' ' '; return 0; }; done
}

# Plays every shard of suite $1, up to $SHARD_JOBS at once, then the suite over their logs.
run_sharded() {
    local base="$1" shard tmp logs="" bad=0 running=0
    tmp="$(mktemp -d)"
    for shard in $(shards_of "$base"); do
        ( run_suite "$base.$shard" > "$tmp/$shard.out" 2>&1; echo $? > "$tmp/$shard.rc" ) &
        running=$((running + 1))
        [ "$running" -ge "${SHARD_JOBS:-4}" ] && { wait -n; running=$((running - 1)); }
    done
    wait
    for shard in $(shards_of "$base"); do
        cat "$tmp/$shard.out"
        [ "$(cat "$tmp/$shard.rc" 2>/dev/null)" = 0 ] || bad=1
        logs="$logs .godot/test-logs/$base.$shard.log"
    done
    rm -rf "$tmp"
    if [ "$bad" -ne 0 ]; then
        printf '  %sFAIL%s %s: a shard failed, so there is nothing to merge\n' "$RED" "$OFF" "$base"
        return 1
    fi
    run_suite "$base" --merge $logs
}

# The Nightly Performance gate (addons/gs_game/tools/gs_game_perf_gate.sh): the latest recorded run against the budgets. Advisory
# unless PERF_GATE=strict; PERF_GATE=off skips it. Skipped quietly where there is no `nightly`.
perf_gate_step() {
    PERF_GAME=fc bash addons/gs_game/tools/gs_game_perf_gate.sh
}

do_test() {
    # Everything after a literal `--` goes to each suite as user args (e.g. `test headless_maps -- --map=ID`).
    SUITE_ARGS=()
    local names=() a
    while [ $# -gt 0 ]; do
        if [ "$1" = "--" ]; then shift; SUITE_ARGS=("$@"); break; fi
        names+=("$1"); shift
    done
    set -- ${names[@]+"${names[@]}"}
    check_addons
    local fails=0 f out
    echo "importing"
    timeout 600 "$GODOT" --headless --path . --import >/dev/null 2>&1

    if [ $# -eq 0 ]; then
        # A delivered pack mounts under res://gs_cloud/: an un-rebased path to the game's own files works
        # here and nowhere else (0.1.69 on the panel servers). Source-only, so it costs nothing.
        if "$ROOT/tools/check_pack_paths.sh" >/dev/null; then
            printf '  %sok%s   every shipped res:// path is rebased\n' "$GRN" "$OFF"
        else
            "$ROOT/tools/check_pack_paths.sh"; fails=$((fails + 1))
        fi
        # tools/screenshot.sh imports first, or the gs_map sky panorama loads as null in a fresh checkout.
        if out=$("$ROOT/tools/check_shot_import.sh" 2>&1); then
            printf '  %sok%s   screenshot.sh imports before it renders\n' "$GRN" "$OFF"
        else
            printf '%s\n' "$out"; fails=$((fails + 1))
        fi
        # The server hot path keeps to the GDScript practices (ci/efficiency/gd-perf-hot.txt); the
        # ratchet only shrinks. Source-only.
        if out=$(python3 "$ROOT/tools/gd_perf_lint.py" 2>&1); then
            printf '  %sok%s   hot scripts: no new GDScript perf violations\n' "$GRN" "$OFF"
        else
            printf '%s\n' "$out" | tail -40; fails=$((fails + 1))
        fi
    fi
    if [ "$PARSE" = 1 ] && [ $# -eq 0 ]; then
        echo "parsing every script"
        parse_all
        fails=$((fails + $?))
        [ "$fails" -eq 0 ] && printf '  %sok%s   every script parses\n' "$GRN" "$OFF"
    fi

    echo "running the suites"
    local scene
    for scene in ${*:-$SUITES}; do
        if [ -n "$(shards_of "${scene%.tscn}")" ]; then
            run_sharded "${scene%.tscn}" || fails=$((fails + 1))
            continue
        fi
        run_suite "${scene%.tscn}" || fails=$((fails + 1))
    done

    [ $# -eq 0 ] && { perf_gate_step || fails=$((fails + 1)); }

    echo
    [ "$fails" -eq 0 ] && { printf '%sall passed%s\n' "$GRN" "$OFF"; return 0; }
    printf '%s%d failed%s\n' "$RED" "$fails" "$OFF"
    return 1
}

# defs_run ADDON_DIR SPEC OUT [--check]: SPEC is "res://file.gd:static_method"; the exporter ships with the addon
# repository (gs-achievements, gs-leaderboard), found through the game's addons/ link.
defs_run() {
    local addon="$1" spec="$2" out="$3" tool; shift 3
    [ -n "$spec" ] || return 0
    tool="$(readlink -f "addons/$addon")/../../tools/export_site_defs.gd"
    [ -f "$tool" ] || die "No exporter at $tool (addons/$addon must link into its repository)." 2
    "$GODOT" --headless --path . --script "$tool" -- --source "${spec%:*}" --method "${spec##*:}" --out "$out" "$@"
}

case "$cmd" in
    defs)
        check_addons
        [ -z "${1:-}" ] || [ "$1" = "--check" ] || die "usage: ./game.sh defs [--check]" 2
        rc=0
        defs_run gs_achievements "res://game/fc_awards.gd:catalogue" deployment/achievement-defs.json "$@" || rc=1
        defs_run gs_leaderboard "res://game/fc_boards.gd:definitions" deployment/leaderboard-defs.json "$@" || rc=1
        exit "$rc"
        ;;
    play)
        check_addons
        [ "${1:-}" = "--" ] && shift
        exec "$GODOT" --path . -- "$@"
        ;;
    online)
        if [ "${1:-}" = "down" ]; then
            exec "$(deploy_dir)/play.sh" down
        fi
        case "${1:-}" in ""|-*) ;; *) PACK="$1"; shift ;; esac
        check_addons
        pack_all
        exec "$(deploy_dir)/play.sh" "$PACK"
        ;;
    server)
        sub="run"
        case "${1:-}" in run|check|config) sub="$1"; shift ;; esac
        check_addons
        pack_all
        [ "${1:-}" = "--" ] && shift
        cd "$(deploy_dir)" || exit 1
        exec ./server "$sub" --game "$PACK" "$@"
        ;;
    test)
        do_test "$@"
        ;;
    soak)
        [ -f tools/soak.tscn ] || die "$GAME_NAME has no bot soak (tools/soak.tscn)." 2
        check_addons
        soak_args=()
        [ -n "${1:-}" ] && { soak_args+=(--map "$1"); shift; }
        [ -n "${1:-}" ] && { soak_args+=(--minutes "$1"); shift; }
        mkdir -p .godot/test-logs
        timeout "$TIMEOUT" "$GODOT" --headless --path . res://tools/soak.tscn -- "${soak_args[@]}" "$@" \
            2>&1 | tee .godot/test-logs/soak.log | grep -E '^SOAK|^soak|^TRACE|SCRIPT ERROR|Parse Error|ERROR|FAIL'
        exit "${PIPESTATUS[0]}"
        ;;
    netchaos)
        [ -x tools/netchaos.sh ] || die "$GAME_NAME has no netchaos rig." 2
        exec tools/netchaos.sh "$@"
        ;;
    perf-gate)
        perf_gate_step
        ;;
    suites)
        if [ "${1:-}" = "--shards" ]; then
            for s in $SUITES; do
                if [ -n "$(shards_of "$s")" ]; then printf '%s\n' $(for sh in $(shards_of "$s"); do echo "$s.$sh"; done); else echo "$s"; fi
            done
            exit 0
        fi
        printf '%s\n' $SUITES
        ;;
    perf)
        [ -x tools/perf_budget.sh ] || die "$GAME_NAME has no perf budget." 2
        exec tools/perf_budget.sh "$@"
        ;;
    visual)
        [ -x tools/visual_check.sh ] || die "$GAME_NAME has no visual check." 2
        exec tools/visual_check.sh "$@"
        ;;
    shot)
        for tool in tools/shot.sh tools/screenshot.sh; do
            [ -x "$tool" ] || continue
            if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
                # The tool's own header comment is its usage.
                sed -n '2,/^[^#]/p' "$tool" | sed '$d' | sed 's/^# \{0,1\}//'
                exit 0
            fi
            exec "$tool" "$@"
        done
        die "$GAME_NAME has no screenshot tool." 2
        ;;
    *)
        usage
        exit 2
        ;;
esac; exit $?  # parsed with the case: bash re-reads the file after a long run, and an edited game.sh gave "unexpected EOF"
