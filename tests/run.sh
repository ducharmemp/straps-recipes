set -euo pipefail

suite=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
export STRAPS_ROOT=$(cd -- "${STRAPS_ROOT:-$suite/../../straps}" && pwd -P)
export RECIPES_TEST_ROOT=$(mktemp -d)
trap 'rm -rf -- "$RECIPES_TEST_ROOT"' EXIT
export HOME="$RECIPES_TEST_ROOT/home"
export XDG_CONFIG_HOME="$RECIPES_TEST_ROOT/config"
export XDG_DATA_HOME="$RECIPES_TEST_ROOT/data"
export XDG_STATE_HOME="$RECIPES_TEST_ROOT/state"
export XDG_CACHE_HOME="$RECIPES_TEST_ROOT/cache"
mkdir -p -- "$HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME"

run() {
  nvim --headless -u NONE -i NONE -l "$suite/recipes_spec.lua"
}

case ${1:-} in
  '') run ;;
  --counterfactual)
    baseline=$(run 2>&1) || { printf '%s\n' "$baseline" >&2; exit 1; }
    printf '%s\n' "$baseline"
    [[ $baseline =~ ^PASS[[:space:]]([1-9][0-9]*)[[:space:]]assertions$ ]]
    count=${BASH_REMATCH[1]}
    for ((index=1; index<=count; index++)); do
      if output=$(STRAPS_RECIPES_INVERT=$index run 2>&1); then
        printf 'Counterfactual %s exited successfully\n%s\n' "$index" "$output" >&2
        exit 1
      fi
      if [[ $output != *"COUNTERFACTUAL $index: "* ]]; then
        printf 'Counterfactual %s failed before reaching its assertion\n%s\n' "$index" "$output" >&2
        exit 1
      fi
    done
    printf 'PASS %s counterfactual assertions\n' "$count"
    ;;
  *) printf 'Usage: bash %s [--counterfactual]\n' "$0" >&2; exit 2 ;;
esac
