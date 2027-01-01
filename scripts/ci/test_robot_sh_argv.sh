#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2027 RexHannes
#
# SPDX-License-Identifier: Apache-2.0

# Regression test for Dasharo/open-source-firmware-validation#1288.
#
# Verifies that shell metacharacters in runner environment variables are passed
# to Robot Framework as data (a single argument) instead of being re-parsed as
# shell syntax by `eval`.
#
# The test stubs `robot` (records argv) and `python` (no-op) in a temporary
# directory, so no DUT, RTE or Robot Framework install is required.
#
# Usage: bash scripts/ci/test_robot_sh_argv.sh

set +u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"

cat > "$T/bin/robot" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$ROBOT_ARGV_FILE"
exit 0
STUB
cat > "$T/bin/python" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
chmod +x "$T/bin/robot" "$T/bin/python"

export PATH="$T/bin:$PATH"
export ALLOW_DIRTY=1 CONFIG=test LOGS_DIR="$T/logs" RUN_DATE=2027_01_01_00_00_00

cd "$ROOT" || { echo "FAIL: cannot enter repo root $ROOT"; exit 1; }
source scripts/lib/robot.sh

fail=0

# 1) Ordinary value must pass through unchanged.
export RTE_IP=10.0.0.1
export ROBOT_ARGV_FILE="$T/normal.argv"
execute_robot dasharo-compatibility/custom-boot-menu-key.robot
if grep -Fxq -- "rte_ip:10.0.0.1" "$T/normal.argv"; then
    echo "PASS: normal RTE_IP passed as one argv element"
else
    echo "FAIL: normal RTE_IP argv element missing or split"
    fail=1
fi

# 2) A value containing shell metacharacters must stay data, not execute.
MARKER="$T/pwned"
export RTE_IP="127.0.0.1; touch $MARKER #"
export ROBOT_ARGV_FILE="$T/inject.argv"
execute_robot dasharo-compatibility/custom-boot-menu-key.robot

if [ -e "$MARKER" ]; then
    echo "FAIL: shell metacharacters in RTE_IP executed (marker exists)"
    fail=1
else
    echo "PASS: no injected command was executed"
fi
if grep -Fxq -- "rte_ip:$RTE_IP" "$T/inject.argv"; then
    echo "PASS: metacharacter value passed as one argv element"
else
    echo "FAIL: metacharacter argv element missing or split"
    fail=1
fi

if [ "$fail" -eq 0 ]; then
    echo "RESULT: PASS"
else
    echo "RESULT: FAIL"
fi
exit $fail
