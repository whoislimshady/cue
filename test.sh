#!/bin/bash
# bash test.sh        fast tests: the agent's decisions, and the helper's protocol
# bash test.sh mac    also presses and types in a small test window of its own
# bash test.sh ai     also gives the model real tasks on a pretend Mac
# bash test.sh eval [model]         37 hard tasks and a score, to compare changes
# bash test.sh collect [model] [n]  saves clean training data from other tasks
# bash test.sh hard [web|code|apps] [1-4]   hard tasks in real apps. Look at
#                     tests/hard_test.swift first: it takes over the keyboard.
set -euo pipefail
cd "$(dirname "$0")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
build() { xcrun swiftc -swift-version 5 -suppress-warnings "$@"; }

build -parse-as-library app/Core.swift app/Dialog.swift app/Talk.swift app/Memory.swift app/Places.swift tests/agent_tests.swift -o "$work/agent" &
swift_build=$!
python3 -m unittest 2>&1 | tail -1
wait "$swift_build"
"$work/agent" | grep -v '^ok' || { "$work/agent" | grep FAIL; exit 1; }

case "${1:-}" in
mac)
  build -parse-as-library -module-name CueMain shared/Controls.swift app/Core.swift app/Dialog.swift app/Talk.swift app/Memory.swift \
    app/MacHands.swift app/Places.swift app/Windows.swift app/Pages.swift tests/mac_test.swift -o "$work/mac"
  "$work/mac" ;;
ai)
  build -O -parse-as-library app/Core.swift app/Dialog.swift app/Talk.swift app/Memory.swift tests/ai_test.swift -o "$work/ai"
  "$work/ai" "${2:-qwen3.5:4b}" ;;
eval | collect | check)
  # eval [model]            the hard score, on a pretend Mac. PART=1/2 runs half of it.
  # collect [model] [n]     n more worlds, whose clean steps go to training/
  build -O -parse-as-library app/Core.swift app/Dialog.swift app/Talk.swift app/Memory.swift tests/eval_world.swift tests/eval.swift -o "$work/eval"
  "$work/eval" "$1" "${2:-qwen3.5:4b}" "${3:-1}" ;;
hard)
  build -O -parse-as-library -module-name CueMain shared/Controls.swift app/Core.swift app/Dialog.swift app/Talk.swift app/Memory.swift \
    app/MacHands.swift app/Places.swift app/Windows.swift app/Pages.swift tests/hard_test.swift -o "$work/hard"
  group="${2:-web}"
  extra=()
  if [ "$group" = web ]; then
    python3 tests/page_server.py & server=$!
    trap 'kill "$server"; rm -rf "$work"' EXIT
    sleep 0.5
  elif [ "$group" = code ]; then
    # A profile and a project of its own. The path must be short for VS Code.
    code="$(mktemp -d)"
    mkdir -p "$code/user/User" "$code/ext" "$code/project"
    printf '# Notes\n\nThe banana bread needs 3 eggs.\n' >"$code/project/notes.md"
    printf 'print("hello")\n' >"$code/project/hello.py"
    echo '{"security.workspace.trust.enabled":false,"workbench.startupEditor":"none","chat.disableAIFeatures":true}' >"$code/user/User/settings.json"
    "/Applications/Visual Studio Code.app/Contents/MacOS/Code" --user-data-dir "$code/user" \
      --extensions-dir "$code/ext" --new-window "$code/project" >/dev/null 2>&1 & editor=$!
    trap 'kill "$editor"; rm -rf "$work" "$code"' EXIT
    sleep 8
    extra=("$editor")
  fi
  "$work/hard" "$group" ${extra[@]+"${extra[@]}"} "${3:-1-99}" ;;
esac
