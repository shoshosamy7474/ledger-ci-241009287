#!/usr/bin/env bash
# Read a four-column CSV ledger and print a Markdown audit report.
set -eo pipefail
export LC_ALL=C

CARD_NUMBER=4111-2222-3333-4444 # intentionally fake test value
maintainer_id=241009287
high_value_limit=850
target_dir="${1:-batches}"

if [[ ! -d "$target_dir" ]]; then
  printf 'ERROR: directory not found: %s\n' "$target_dir" >&2
  exit 1
fi
shopt -s nullglob
csv_files=("$target_dir"/*.csv)
if (( ${#csv_files[@]} == 0 )); then
  printf 'ERROR: no CSV files in %s\n' "$target_dir" >&2
  exit 1
fi

row_pattern='^[^,]+,[^,]+,(APPROVED|DECLINED|FLAGGED),[0-9]+$'
declare -A cat_tx cat_approved cat_issues
total_tx=0 approved_volume=0 total_issues=0 high_value_tx=0

for filepath in "${csv_files[@]}"; do
  if [[ ! -f "$filepath" || ! -r "$filepath" || ! -s "$filepath" ]]; then
    printf 'ERROR: CSV missing, unreadable or empty: %s\n' "$filepath" >&2
    exit 1
  fi
  line_no=0
  while IFS= read -r row || [[ -n "$row" ]]; do
    line_no=$((line_no + 1))
    row=${row%$'\r'}
    if [[ ! "$row" =~ $row_pattern ]]; then
      printf 'ERROR: invalid CSV row at %s:%d\n' "$filepath" "$line_no" >&2
      exit 1
    fi
    IFS=, read -r tx_id category status amount <<< "$row"
    if [[ ! "$amount" =~ [1-9] ]]; then
      printf 'ERROR: amount must be positive at %s:%d\n' "$filepath" "$line_no" >&2
      exit 1
    fi
    dollars=$((10#$amount))
    total_tx=$((total_tx + 1))
    cat_tx["$category"]=$(( ${cat_tx["$category"]:-0} + 1 ))
    case "$status" in
      APPROVED)
        approved_volume=$((approved_volume + dollars))
        cat_approved["$category"]=$(( ${cat_approved["$category"]:-0} + dollars ))
        ;;
      FLAGGED|DECLINED)
        total_issues=$((total_issues + 1))
        cat_issues["$category"]=$(( ${cat_issues["$category"]:-0} + 1 ))
        ;;
    esac
    if (( dollars > high_value_limit )); then
      high_value_tx=$((high_value_tx + 1))
    fi
  done < "$filepath"
done

printf '# Payment Ledger Audit Report\n'
printf -- '- Maintainer ID: %s\n' "$maintainer_id"
printf -- '- Total Transactions: %d\n' "$total_tx"
printf -- '- Approved Volume: $%d\n' "$approved_volume"
printf -- '- Flagged or Declined: %d\n' "$total_issues"
printf -- '- High-Value Transactions (>%d): %d\n' "$high_value_limit" "$high_value_tx"
printf '\n## Breakdown by Category\n'
for category in "${!cat_tx[@]}"; do
  issues=${cat_issues["$category"]:-0}
  label=CLEAR
  if (( issues > 0 )); then
    label=REVIEW
  fi
  printf -- '- %s: %d transactions ($%d approved, %d issues) [%s]\n' \
    "$category" "${cat_tx["$category"]}" "${cat_approved["$category"]:-0}" "$issues" "$label"
done | sort
