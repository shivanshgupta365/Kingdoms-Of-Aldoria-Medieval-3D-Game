#!/bin/zsh

set -eu
set -o pipefail

ROOT="${0:A:h:h}"
GODOT="${GODOT:-$ROOT/../.tools/godot/Godot.app/Contents/MacOS/Godot}"
EVIDENCE="$ROOT/tests/evidence"
QA_TIMEOUT_SECONDS="${QA_TIMEOUT_SECONDS:-420}"
QUEST_ROUTE_QA_TIMEOUT_SECONDS="${QUEST_ROUTE_QA_TIMEOUT_SECONDS:-900}"
RENDERER_COOLDOWN_SECONDS="${RENDERER_COOLDOWN_SECONDS:-10}"
mkdir -p "$EVIDENCE"
rm -f "$EVIDENCE/qa_run.json" "$EVIDENCE/endurance_parser.log"

if [[ ! -x "$GODOT" ]]; then
	print -u2 "QA FAIL: Godot executable not found at $GODOT"
	exit 1
fi

assert_renderer_exclusive() {
	local ignored_pid="${1:-}"
	PYTHONPATH="$ROOT/tools" python3 - "$ignored_pid" <<'PY'
import sys

from release_common import assert_renderer_exclusive

ignored = {int(sys.argv[1])} if len(sys.argv) > 1 and sys.argv[1] else set()
assert_renderer_exclusive(ignore_pids=ignored)
PY
}

run_clean() {
	local name="$1"
	local marker="$2"
	shift 2
	local engine_log="$EVIDENCE/${name}.log"
	local console_log="/tmp/aldoria-${name}-console.log"
	assert_renderer_exclusive
	rm -f "$engine_log" "$console_log"
	set +e
	"$GODOT" "$@" --log-file "$engine_log" >"$console_log" 2>&1 &
	local godot_pid=$!
	local started=$SECONDS
	local timed_out=0
	local exclusivity_failed=0
	local runtime_log_failed=0
	while kill -0 "$godot_pid" 2>/dev/null; do
		if ! assert_renderer_exclusive "$godot_pid"; then
			exclusivity_failed=1
			kill -TERM "$godot_pid" 2>/dev/null || true
			for _wait_tick in 1 2 3 4 5; do
				kill -0 "$godot_pid" 2>/dev/null || break
				sleep 1
			done
			kill -KILL "$godot_pid" 2>/dev/null || true
			break
		fi
		# A strict lane cannot recover from an emitted script/shader/runtime error
		# or failed assertion. Stop immediately instead of spending minutes on the
		# remainder of a result that is already ineligible for release evidence.
		if rg -q 'SCRIPT ERROR|SHADER ERROR|ERROR:|WARNING:|CRASH|FATAL|FAIL:|ALDORIA_(TESTS|ACCEPTANCE)_FAIL' "$engine_log" "$console_log" 2>/dev/null; then
			runtime_log_failed=1
			kill -TERM "$godot_pid" 2>/dev/null || true
			for _wait_tick in 1 2 3 4 5; do
				kill -0 "$godot_pid" 2>/dev/null || break
				sleep 1
			done
			kill -KILL "$godot_pid" 2>/dev/null || true
			break
		fi
		if (( SECONDS - started >= QA_TIMEOUT_SECONDS )); then
			timed_out=1
			kill -TERM "$godot_pid" 2>/dev/null || true
			for _wait_tick in 1 2 3 4 5; do
				kill -0 "$godot_pid" 2>/dev/null || break
				sleep 1
			done
			kill -KILL "$godot_pid" 2>/dev/null || true
			break
		fi
		sleep 1
	done
	wait "$godot_pid"
	local exit_code=$?
	set -e
	# Apply the Metal drain interval even to failed, timed-out or rejected runs so
	# an immediate retry cannot inherit outstanding Forward+ command buffers.
	sleep "$RENDERER_COOLDOWN_SECONDS"
	if (( ! exclusivity_failed )); then
		assert_renderer_exclusive
	fi
	if (( exclusivity_failed )); then
		print -u2 "QA FAIL: $name lost exclusive renderer ownership and was terminated"
		cat "$console_log" >&2
		exit 125
	fi
	if (( timed_out )); then
		print -u2 "QA FAIL: $name exceeded ${QA_TIMEOUT_SECONDS}s and was terminated"
		cat "$console_log" >&2
		exit 124
	fi
	if (( runtime_log_failed )); then
		print -u2 "QA FAIL: $name emitted a strict runtime failure and was terminated early"
		rg -n 'SCRIPT ERROR|SHADER ERROR|ERROR:|WARNING:|CRASH|FATAL|FAIL:|ALDORIA_(TESTS|ACCEPTANCE)_FAIL' "$engine_log" "$console_log" >&2 || true
		exit 1
	fi
	if (( exit_code != 0 )); then
		print -u2 "QA FAIL: $name exited $exit_code"
		cat "$console_log" >&2
		exit "$exit_code"
	fi
	if rg -n 'SCRIPT ERROR|ERROR:|WARNING:|CRASH|FATAL|FAIL:|ALDORIA_(TESTS|ACCEPTANCE)_FAIL' "$engine_log" "$console_log" >/tmp/aldoria-${name}-errors.log; then
		print -u2 "QA FAIL: $name emitted an error despite exit code 0"
		cat /tmp/aldoria-${name}-errors.log >&2
		exit 1
	fi
	if [[ -n "$marker" ]] && ! rg -q "$marker" "$engine_log" "$console_log"; then
		print -u2 "QA FAIL: $name did not emit required marker: $marker"
		exit 1
	fi
	cat "$console_log"
}

run_clean editor_compile "" --headless --editor --path "$ROOT" --quit
# Freeze the runtime inputs only after the editor/import pass has settled any
# generated GLB dependencies.  The final recorder rejects a source change
# during unit, focused Adventure, or the remaining strict lanes.
QA_SOURCE_SHA256="$(python3 "$ROOT/tools/release_evidence.py" --root "$ROOT" source-hash)"
# Run unit coverage as a normal project scene so autoloads and global script
# classes are registered before the test script is compiled. A `--script`
# SceneTree entrypoint compiles before project autoload identifiers exist and
# can print a false PASS after dependent controller scripts fail to compile.
run_clean unit_runtime 'ALDORIA_TESTS_PASS' --headless --path "$ROOT" --scene res://tests/TestRunner.tscn
run_clean hud_navigation 'ALDORIA_HUD_NAVIGATION_PASS' --headless --path "$ROOT" --scene res://tests/HudNavigationTest.tscn
run_clean adventure_runtime 'ALDORIA_ACCEPTANCE_PASS mode=adventure runtime_interactions=verified' --headless --path "$ROOT" --scene res://tests/WorldSmoke.tscn --test-mode=adventure
run_clean free_roam_runtime 'ALDORIA_ACCEPTANCE_PASS mode=free_roam runtime_interactions=verified' --headless --path "$ROOT" --scene res://tests/WorldSmoke.tscn --test-mode=free_roam
QA_TIMEOUT_SECONDS="$QUEST_ROUTE_QA_TIMEOUT_SECONDS" run_clean quest_route_runtime 'ALDORIA_QUEST_ROUTE_PASS .*stages=13 interactions=33 teleports=0' --headless --path "$ROOT" --scene res://tests/QuestRouteAcceptance.tscn
run_clean endurance_driver 'ALDORIA_GAMEPLAY_ENDURANCE_FINAL status=pass' --headless --path "$ROOT" --scene res://scenes/Main.tscn --autostart=adventure --aldoria-endurance --aldoria-endurance-test-seconds=14
python3 "$ROOT/tools/release_pipeline.py" endurance-self-test >"$EVIDENCE/endurance_parser.log" 2>&1
cat "$EVIDENCE/endurance_parser.log"
python3 "$ROOT/tools/release_evidence.py" --root "$ROOT" record-qa --expected-source-sha256 "$QA_SOURCE_SHA256"

print "ALDORIA_STRICT_QA_PASS compile,unit,hud_navigation,adventure,free_roam,quest_route,endurance_driver,endurance_parser logs=clean"
