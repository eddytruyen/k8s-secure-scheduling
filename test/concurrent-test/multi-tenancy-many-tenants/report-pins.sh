#!/usr/bin/env bash
# klastospin pin report of one experiment 14 step: how many of the step's G tenant classes UCSS had pinned (frozen)
# when the measured pass started and during it. Writes <step-dir>/pins.txt (informational; nothing fails on it).
# Called by run-concurrent-multitenancy-many-tenants-evaluation.sh after each klastospin measured pass.
#
#   report-pins.sh <step-dir> <G> <namespace-prefix>
#
#   at start  <step-dir>/logs/csi-at-start.json, the CSI the harness saved when the measured pass started. A pinned
#             tenant class is in constrainedClasses but not in constrainedInterClasses (the webhook admits its pods
#             ungated; an interclass one is gated). A warm step with UCSS_PIN_TTL_SECONDS (TODO 121) starts on the
#             pins of its warm-up: its last pod leaves, UCSS keeps the pin ("retained on [...]") and the measured pass
#             logs no new "frozen" line. Without the TTL the pins drop with the warm-up's pods.
#   during    <step-dir>/logs/ucss.log, followed from the measured start: "[Pins] v<n> frozen <class>:" lines.
# The step ran on the interclass path only if no class was pinned at the start nor during the pass (WARNING).
# (The pin state is read from the CSI, not from the UCSS log before the pass: kubectl logs returns only the current,
# rotated log file, which may start after the warm-up.)
set -u
dir="$1"; G="$2"; prefix="$3"
csi="$dir/logs/csi-at-start.json"
ucss="$dir/logs/ucss.log"
if [ -s "$csi" ]; then
  at_start=$(python3 - "$csi" "tenant:$prefix" <<'PY'
import json, sys
spec = json.load(open(sys.argv[1])).get("spec", {})
inter = set(spec.get("constrainedInterClasses") or [])
pinned = [c for c in spec.get("constrainedClasses") or [] if sys.argv[2] in c and c not in inter]
print("\n".join(sorted(pinned)))
PY
)
  nb=$(printf '%s\n' "$at_start" | grep -c . || true)
else
  at_start=""; nb="?"
fi
during=$( { grep -F "[Pins]" "$ucss" 2>/dev/null || true; } | grep -F "tenant:$prefix" \
          | grep -oE "v[0-9]+ frozen [^ ]+" | cut -d" " -f3 | sed 's/:$//' | sort -u)
unfrozen=$( { grep -F "[Pins]" "$ucss" 2>/dev/null || true; } | grep -F "tenant:$prefix" | grep -cE "v[0-9]+ unfrozen " || true)
nd=$(printf '%s\n' "$during" | grep -c . || true)
nu=$(printf '%s\n%s\n' "$at_start" "$during" | grep . | sort -u | wc -l)
{ echo "pins: $nu of $G tenant classes pinned: $nb frozen when the measured pass started, $nd frozen during it ($unfrozen unfreeze events)"
  { grep -F "[Pins]" "$ucss" 2>/dev/null || true; } | tail -3; } > "$dir/pins.txt"
if [ "$nu" -eq 0 ] && [ "$nb" = "?" ]; then
  echo "NOTE: no pin during the pass and no CSI saved at its start (step from before report-pins.sh): the pins at the start are unknown" >> "$dir/pins.txt"
elif [ "$nu" -eq 0 ]; then
  echo "WARNING: no pin at the start nor during the pass: the step ran on the interclass path" >> "$dir/pins.txt"
fi
cat "$dir/pins.txt"
exit 0
