#!/usr/bin/env bash
# The Bugpup's test suite.
#
# Runs the agent's self test: the bug lab (four planted bugs, all four
# must be caught with 3/3 replays) and the clean lab (the same world
# with the bugs fixed, which must report nothing).
#
# Usage (from your Godot project's root):
#   bash addons/bugpup/tests/run_tests.sh
#
# It prints the real output of the run - there is no summary file to
# trust, the output IS the proof.

set -uo pipefail

# How many tests ran, and how many there are. The summary is printed on
# the way out, so a failure still says how far the suite got.
TESTS_RAN=0
TESTS_EXPECTED=16
trap 'echo ""; echo "TESTS: $TESTS_RAN of $TESTS_EXPECTED ran"' EXIT

# This script lives at <project>/addons/bugpup/tests/run_tests.sh
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/../../.." && pwd)"
GODOT_BIN="${GODOT_BIN:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1 && [ ! -x "$GODOT_BIN" ]; then
	echo "Godot not found: $GODOT_BIN"
	echo "Set GODOT_BIN to the Godot 4.3+ binary and try again."
	exit 1
fi

echo "project: $PROJECT_DIR"
echo "godot:   $GODOT_BIN"
"$GODOT_BIN" --version
echo ""

echo "=== parse check ==="
for script in \
	res://addons/bugpup/agent.gd \
	res://addons/bugpup/bugpup_api.gd \
	res://addons/bugpup/agent_panel.gd \
	res://addons/bugpup/tests/bug_lab.tscn.gd \
	res://addons/bugpup/tests/slow_fall_lab.tscn.gd \
	res://addons/bugpup/tests/freeze_lab.tscn.gd \
	res://addons/bugpup/tests/harness.gd \
	res://addons/bugpup/tests/replay_test.gd \
	res://addons/bugpup/tests/freeze_test.gd \
	res://addons/bugpup/tests/exit_action_test.gd \
	res://addons/bugpup/tests/teleport_test.gd \
	res://addons/bugpup/tests/animation_test.gd \
	res://addons/bugpup/tests/menu_lab.tscn.gd \
	res://addons/bugpup/tests/coverage_test.gd \
	res://addons/bugpup/tests/logger_test.gd \
	res://addons/bugpup/tests/error_lab.tscn.gd; do
	if [ ! -f "$PROJECT_DIR/${script#res://}" ]; then
		echo "  SKIP $script (not present)"
		continue
	fi
	out="$("$GODOT_BIN" --headless --path "$PROJECT_DIR" --check-only --script "$script" 2>&1)"
	if [ $? -eq 0 ]; then
		echo "  OK   $script"
	else
		echo "  FAIL $script"
		echo "$out"
		exit 1
	fi
done
echo ""

echo "=== the self test ==="
"$GODOT_BIN" --headless --path "$PROJECT_DIR" \
	--script res://addons/bugpup/tests/harness.gd
STATUS=$?
TESTS_RAN=$((TESTS_RAN+1))

echo ""
if [ $STATUS -ne 0 ]; then
	echo "SELF TEST FAILED (exit $STATUS)"
	exit $STATUS
fi
echo "SELF TEST PASSED"

# The replay test: a finding that needs TIME to develop must still be
# confirmable. It failed once, because the replay stopped too early.
echo ""
echo "=== the replay test ==="
"$GODOT_BIN" --headless --path "$PROJECT_DIR" \
	--script res://addons/bugpup/tests/replay_test.gd
REPLAY_STATUS=$?
TESTS_RAN=$((TESTS_RAN+1))

echo ""
if [ $REPLAY_STATUS -eq 0 ]; then
	echo "REPLAY TEST PASSED"
else
	echo "REPLAY TEST FAILED (exit $REPLAY_STATUS)"
fi

# The freeze test: a body that stops when it should not is a freeze,
# but a body that stops ON PURPOSE is not. The test plants one body
# for each way a game can say "leave this one alone" and checks that
# each is ignored, and that the body the bot really drives is still
# reported.
echo ""
echo "=== the freeze test ==="
"$GODOT_BIN" --headless --path "$PROJECT_DIR" \
	--script res://addons/bugpup/tests/freeze_test.gd
FREEZE_STATUS=$?
TESTS_RAN=$((TESTS_RAN+1))

echo ""
if [ $FREEZE_STATUS -eq 0 ]; then
	echo "FREEZE TEST PASSED"
else
	echo "FREEZE TEST FAILED (exit $FREEZE_STATUS)"
fi

# The exit action test: the bot must never press an action that takes
# the player out of the run. It did once, and the game quit in the
# middle of the session - the run then looked like it had found nothing.
echo ""
echo "=== the exit action test ==="
"$GODOT_BIN" --headless --path "$PROJECT_DIR" \
	--script res://addons/bugpup/tests/exit_action_test.gd
EXIT_STATUS=$?
TESTS_RAN=$((TESTS_RAN+1))

echo ""
if [ $EXIT_STATUS -eq 0 ]; then
	echo "EXIT ACTION TEST PASSED"
else
	echo "EXIT ACTION TEST FAILED (exit $EXIT_STATUS)"
fi

# The teleport test: a body that is PUT on the other side of a wall is
# not a body that went through it. Games respawn a player by setting
# its position, and the ray from the old position to the new one
# crosses whatever is in between.
echo ""
echo "=== the teleport test ==="
"$GODOT_BIN" --headless --path "$PROJECT_DIR" \
	--script res://addons/bugpup/tests/teleport_test.gd
TELEPORT_STATUS=$?
TESTS_RAN=$((TESTS_RAN+1))

echo ""
if [ $TELEPORT_STATUS -eq 0 ]; then
	echo "TELEPORT TEST PASSED"
else
	echo "TELEPORT TEST FAILED (exit $TELEPORT_STATUS)"
fi

# The animation test: a body whose movement comes from an
# AnimationPlayer is not jittering. An elevator that goes up and down
# on purpose is not a bug.
echo ""
echo "=== the animation test ==="
"$GODOT_BIN" --headless --path "$PROJECT_DIR" \
	--script res://addons/bugpup/tests/animation_test.gd
ANIMATION_STATUS=$?
TESTS_RAN=$((TESTS_RAN+1))

echo ""
if [ $ANIMATION_STATUS -eq 0 ]; then
	echo "ANIMATION TEST PASSED"
else
	echo "ANIMATION TEST FAILED (exit $ANIMATION_STATUS)"
fi

if [ $REPLAY_STATUS -ne 0 ]; then
	exit $REPLAY_STATUS
fi
if [ $FREEZE_STATUS -ne 0 ]; then
	exit $FREEZE_STATUS
fi
if [ $EXIT_STATUS -ne 0 ]; then
	exit $EXIT_STATUS
fi
if [ $TELEPORT_STATUS -ne 0 ]; then
	exit $TELEPORT_STATUS
fi

echo ""
echo "=== the physics-motion test ==="
"$GODOT_BIN" --headless --path "$PROJECT_DIR" \
	--script res://addons/bugpup/tests/physics_motion_test.gd
PHYSICS_MOTION_STATUS=$?
TESTS_RAN=$((TESTS_RAN+1))

echo ""
if [ $PHYSICS_MOTION_STATUS -eq 0 ]; then
	echo "THE PHYSICS-MOTION TEST PASSED"
else
	echo "THE PHYSICS-MOTION TEST FAILED (exit $PHYSICS_MOTION_STATUS)"
fi

echo ""
echo "=== the level-extents test ==="
"$GODOT_BIN" --headless --path "$PROJECT_DIR" \
	--script res://addons/bugpup/tests/level_extents_test.gd
LEVEL_EXTENTS_STATUS=$?
TESTS_RAN=$((TESTS_RAN+1))

echo ""
if [ $LEVEL_EXTENTS_STATUS -eq 0 ]; then
	echo "THE LEVEL-EXTENTS TEST PASSED"
else
	echo "THE LEVEL-EXTENTS TEST FAILED (exit $LEVEL_EXTENTS_STATUS)"
fi

echo ""
echo "=== the wall-sweep test ==="
"$GODOT_BIN" --headless --path "$PROJECT_DIR" \
	--script res://addons/bugpup/tests/wall_sweep_test.gd
WALL_SWEEP_STATUS=$?
TESTS_RAN=$((TESTS_RAN+1))

echo ""
if [ $WALL_SWEEP_STATUS -eq 0 ]; then
	echo "THE WALL-SWEEP TEST PASSED"
else
	echo "THE WALL-SWEEP TEST FAILED (exit $WALL_SWEEP_STATUS)"
fi

echo ""
echo "=== the partial-reproduction test ==="
"$GODOT_BIN" --headless --path "$PROJECT_DIR" \
	--script res://addons/bugpup/tests/partial_test.gd
PARTIAL_STATUS=$?
TESTS_RAN=$((TESTS_RAN+1))

echo ""
if [ $PARTIAL_STATUS -eq 0 ]; then
	echo "THE PARTIAL-REPRODUCTION TEST PASSED"
else
	echo "THE PARTIAL-REPRODUCTION TEST FAILED (exit $PARTIAL_STATUS)"
fi

if [ $ANIMATION_STATUS -ne 0 ]; then
	exit $ANIMATION_STATUS
fi
if [ $PHYSICS_MOTION_STATUS -ne 0 ]; then
	exit $PHYSICS_MOTION_STATUS
fi
if [ $LEVEL_EXTENTS_STATUS -ne 0 ]; then
	exit $LEVEL_EXTENTS_STATUS
fi
if [ $WALL_SWEEP_STATUS -ne 0 ]; then
	exit $WALL_SWEEP_STATUS
fi
if [ $PARTIAL_STATUS -ne 0 ]; then
	exit $PARTIAL_STATUS
fi


echo ""
echo "=== the jitter-in-place test ==="
"$GODOT_BIN" --headless --path "$PROJECT_DIR" \
	--script res://addons/bugpup/tests/jitter_place_test.gd
JITTER_PLACE_STATUS=$?
TESTS_RAN=$((TESTS_RAN+1))
if [ $JITTER_PLACE_STATUS -ne 0 ]; then
	exit $JITTER_PLACE_STATUS
fi

echo ""
echo "=== the lag-spike test ==="
"$GODOT_BIN" --headless --path "$PROJECT_DIR" \
	--script res://addons/bugpup/tests/lag_spike_test.gd
LAG_SPIKE_STATUS=$?
TESTS_RAN=$((TESTS_RAN+1))
if [ $LAG_SPIKE_STATUS -ne 0 ]; then
	exit $LAG_SPIKE_STATUS
fi

echo ""
echo "=== the extents test ==="
"$GODOT_BIN" --headless --path "$PROJECT_DIR" \
	--script res://addons/bugpup/tests/extents_test.gd
EXTENTS_STATUS=$?
TESTS_RAN=$((TESTS_RAN+1))
if [ $EXTENTS_STATUS -ne 0 ]; then
	exit $EXTENTS_STATUS
fi

echo ""
echo "=== the out-of-tree test ==="
"$GODOT_BIN" --headless --path "$PROJECT_DIR" \
	--script res://addons/bugpup/tests/out_of_tree_test.gd
OUT_OF_TREE_STATUS=$?
TESTS_RAN=$((TESTS_RAN+1))
if [ $OUT_OF_TREE_STATUS -ne 0 ]; then
	exit $OUT_OF_TREE_STATUS
fi

# The coverage test: a report that says "no bugs found" has to say
# what was PLAYED, and it has to WARN when the run did not really play
# the game. The menu lab warns; the clean lab must not - a warning on
# every run would be noise.
echo ""
echo "=== the coverage test ==="
"$GODOT_BIN" --headless --path "$PROJECT_DIR" \
	--script res://addons/bugpup/tests/coverage_test.gd
COVERAGE_STATUS=$?
TESTS_RAN=$((TESTS_RAN+1))
if [ $COVERAGE_STATUS -ne 0 ]; then
	exit $COVERAGE_STATUS
fi

# The logger test: the agent reads the game's OWN errors through the
# engine's Logger hook (OS.add_logger, Godot 4.5 and later). The error
# lab's errors must be listed with their counts and their file and
# line; the clean lab must list nothing.
echo ""
echo "=== the logger test ==="
"$GODOT_BIN" --headless --path "$PROJECT_DIR" \
	--script res://addons/bugpup/tests/logger_test.gd
LOGGER_STATUS=$?
TESTS_RAN=$((TESTS_RAN+1))
if [ $LOGGER_STATUS -ne 0 ]; then
	exit $LOGGER_STATUS
fi

exit 0
