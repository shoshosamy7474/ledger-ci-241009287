#!/usr/bin/env bash
# Run all five checks and fail CI if at least one check fails.
export LC_ALL=C
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." || exit 1
shopt -s nullglob
failures=0

fail() {
  printf '[FAIL] %s\n' "$*" >&2
  failures=$((failures + 1))
}

check_structure() {
  local path
  for path in batches scripts tests/sample_batches; do
    [[ -d "$path" ]] || fail "Missing directory: $path"
  done
  for path in scripts/generate_ledger.sh scripts/check_ledger.sh \
    batches/batch1.csv batches/batch2.csv tests/sample_batches/sample.csv tests/expected_output.txt; do
    [[ -f "$path" ]] || fail "Missing file: $path"
  done
}

check_scripts() {
  local script first_line
  local -a script_files=(scripts/*.sh)
  if (( ${#script_files[@]} == 0 )); then
    fail 'No Bash scripts to check'
    return
  fi
  for script in "${script_files[@]}"; do
    first_line=
    IFS= read -r first_line < "$script"
    if [[ "$first_line" != '#!/usr/bin/env bash' && "$first_line" != '#!/bin/bash' ]]; then
      fail "Incorrect Bash shebang: $script"
    fi
    [[ -x "$script" ]] || fail "Script is not executable: $script"
    bash -n "$script" || fail "Bash syntax error: $script"
  done
}

check_secrets() {
  local scan_status=0 marker_locations
  # Save only matching file names and line numbers, not credential values.
  marker_locations=$(set -o pipefail; grep -rnE --exclude='check_ledger.sh' \
    'CARD_NUMBER=|CVV=|SECRET_KEY=' batches/ scripts/ | cut -d: -f1-2) || scan_status=$?
  case "$scan_status" in
    0) fail "Secret marker found at: $marker_locations" ;;
    1) : ;; # grep returns 1 when there are no matches.
    *) fail "Secret scan could not finish (status $scan_status)" ;;
  esac
}

check_batches() {
  local filepath row tx_id category status amount extra line_no
  local shape='^[^,]+,[^,]+,[^,]+,[^,]+$'
  local -a csv_files=(batches/*.csv)
  if (( ${#csv_files[@]} == 0 )); then
    fail 'No production CSV files to validate'
    return
  fi
  for filepath in "${csv_files[@]}"; do
    if [[ ! -f "$filepath" || ! -r "$filepath" || ! -s "$filepath" ]]; then
      fail "CSV missing, unreadable or empty: $filepath"
      continue
    fi
    line_no=0
    while IFS= read -r row || [[ -n "$row" ]]; do
      line_no=$((line_no + 1))
      row=${row%$'\r'}
      IFS=, read -r tx_id category status amount extra <<< "$row"
      if [[ ! "$row" =~ $shape || -z "$tx_id" || -z "$category" || -n "$extra" ]]; then
        fail "Expected exactly four non-empty columns at $filepath:$line_no"
        continue
      fi
      [[ "$status" =~ ^(APPROVED|DECLINED|FLAGGED)$ ]] || fail "Invalid status at $filepath:$line_no"
      if [[ ! "$amount" =~ ^[0-9]+$ || ! "$amount" =~ [1-9] ]]; then
        fail "Amount must be a positive integer at $filepath:$line_no"
      fi
    done < "$filepath"
  done
}

check_functional_test() {
  local actual
  actual=$(mktemp) || { fail 'Could not create temporary test output'; return; }
  if ./scripts/generate_ledger.sh tests/sample_batches > "$actual"; then
    diff -u "$actual" tests/expected_output.txt || fail 'Sample report differs from expected output'
  else
    fail 'Generator failed on the sample batches'
  fi
  rm -f -- "$actual"
}

for phase in structure scripts secrets batches functional_test; do
  printf '[CHECK] %s\n' "$phase"
  "check_$phase"
done

if (( failures == 0 )); then
  printf 'RESULT: ALL CHECKS PASSED!\n'
  exit 0
fi
printf 'RESULT: %d CHECK(S) FAILED!\n' "$failures" >&2
exit 1
