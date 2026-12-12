set -euo pipefail

suite=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
STRAPS_ROOT=$(cd -- "${STRAPS_ROOT:-$suite/../../straps}" && pwd -P)
export STRAPS_ROOT
if [[ -z ${STRAPS_RECIPES_SQLITE_LIB:-} ]]; then
  printf 'Set STRAPS_RECIPES_SQLITE_LIB to the absolute path of the SQLite shared library\n' >&2
  exit 2
fi
RECIPES_TEST_ROOT=$(cd -- "$(mktemp -d)" && pwd -P)
export RECIPES_TEST_ROOT
trap 'rm -rf -- "$RECIPES_TEST_ROOT"' EXIT
export HOME="$RECIPES_TEST_ROOT/home"
export XDG_CONFIG_HOME="$RECIPES_TEST_ROOT/config"
export XDG_DATA_HOME="$RECIPES_TEST_ROOT/data"
export XDG_CACHE_HOME="$RECIPES_TEST_ROOT/cache"
mkdir -p -- "$HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_CACHE_HOME"

run() {
  XDG_STATE_HOME=$(mktemp -d -p "$RECIPES_TEST_ROOT") nvim --headless -u NONE -i NONE -l "$suite/recipes_spec.lua"
}

case ${1:-} in
  '') run ;;
  --counterfactual)
    baseline=$(run 2>&1) || { printf '%s\n' "$baseline" >&2; exit 1; }
    printf '%s\n' "$baseline"
    [[ $baseline =~ ^PASS[[:space:]]([1-9][0-9]*)[[:space:]]assertions$ ]] || { printf "Baseline output is not a single PASS line\n" >&2; exit 1; }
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
