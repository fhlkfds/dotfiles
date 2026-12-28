#!/usr/bin/env bash
# Clear the active Wayland clipboard and wipe clipboard history while preserving
# pinned entries.
#
# Usage: clipboard-wipe.sh [pinned-id ...] | --pins JSON
# Use selective deletion so pins keep their IDs and a concurrent refresh never
# observes an empty database between wiping and restoring pins.

set -euo pipefail

if [[ ${1:-} == --pins ]]; then
  (($# == 2)) || exit 2
  # Capture the complete successful output, never partially resolved pins.
  resolved=$(python3 "${BASH_SOURCE[0]%/*}/clipboard-pins.py" resolve "$2") || exit 1
  mapfile -t pinned_ids <<< "$resolved"
else
  pinned_ids=("$@")
fi

declare -A keep=()
for id in "${pinned_ids[@]}"; do
  [[ $id =~ ^[0-9]+$ ]] && keep[$id]=1
done

# Clear the live clipboard before mutating history. If this fails, leave the
# database untouched so the UI can report the failure without losing entries.
wl-copy --clear || exit 1

if ((${#keep[@]} == 0)); then
  cliphist wipe
else
  # One snapshot decides what goes, so entries copied meanwhile are kept.
  lines=$(cliphist list) || exit 1
  drop=()
  while IFS= read -r line; do
    id=${line%%$'\t'*}
    [[ $id =~ ^[0-9]+$ ]] || continue
    [[ -v keep[$id] ]] || drop+=("$id")
  done <<< "$lines"
  # One delete for all rows: a delete per row cost ~4 ms each, ~0.7 s for 200
  # rows, which pushed the screen lock past its 2 s cleanup deadline. It takes
  # one ID per line and rejects a blank or garbled line before deleting any.
  # Bare IDs also keep a long preview from hitting cliphist's line limit.
  if ((${#drop[@]})); then
    printf '%s\n' "${drop[@]}" | cliphist delete
  fi
fi
