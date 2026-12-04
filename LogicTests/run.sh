#!/bin/zsh
# George's tests, in the place Apps/Tools/upload.sh looks for them (LogicTests/run.sh),
# so every upload runs them first (2026-12-04).
#
# George's tests are ordinary XCTest: GeorgeCoreTests (Foundation-only logic) and
# GeorgeTests (database, PDF, sync-status wording, inside the app). The George
# scheme's test action runs both, on one throwaway iPhone simulator that is
# deleted afterwards. Unsigned is fine: under tests George uses an in-memory
# database and never talks to iCloud.
set -uo pipefail
HERE=${0:A:h}
ROOT=${HERE:h}
WORK=$(mktemp -d "${TMPDIR:-/tmp}/george-tests.XXXXXX")
UDID=""
cleanup() {
  [[ -n $UDID ]] && { xcrun simctl shutdown "$UDID" >/dev/null 2>&1; xcrun simctl delete "$UDID" >/dev/null 2>&1; }
  rm -rf "$WORK"
}
trap cleanup EXIT

if [[ ! -d "$ROOT/George.xcodeproj" ]]; then
  command -v xcodegen >/dev/null || PATH="$HOME/.local/bin:$PATH"
  xcodegen generate --spec "$ROOT/project.yml" --project "$ROOT" --quiet || { echo "xcodegen generate failed" >&2; exit 1; }
fi

RUNTIME=$(xcrun simctl list runtimes -j | /usr/bin/python3 -c "import json,sys; r=[x for x in json.load(sys.stdin)['runtimes'] if x['isAvailable'] and x['platform']=='iOS']; print(sorted(r,key=lambda x:[int(p) for p in x['version'].split('.')])[-1]['identifier'])")
TYPE=$(xcrun simctl list devicetypes -j | /usr/bin/python3 -c "import json,sys; d=[x for x in json.load(sys.stdin)['devicetypes'] if x['name'].startswith('iPhone 1') and 'Pro' in x['name'] and 'Max' not in x['name']]; print(d[-1]['identifier'])")
UDID=$(xcrun simctl create "george-tests" "$TYPE" "$RUNTIME") || { echo "couldn't create a simulator" >&2; exit 1; }

xcodebuild test -project "$ROOT/George.xcodeproj" -scheme George -destination "id=$UDID" \
  -derivedDataPath "$WORK/dd" -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO > "$WORK/test.log" 2>&1
rc=$?
passed=$(grep -cE "^Test Case '.*' passed" "$WORK/test.log")
failed=$(grep -cE "^Test Case '.*' failed" "$WORK/test.log")
grep -E "error:|' failed \(" "$WORK/test.log" | sed "s#$ROOT/##" | head -20
echo "$passed passed, $failed failed"
if (( rc != 0 || failed > 0 || passed == 0 )); then
  [[ $rc -ne 0 && $failed -eq 0 ]] && tail -15 "$WORK/test.log"
  exit 1
fi
