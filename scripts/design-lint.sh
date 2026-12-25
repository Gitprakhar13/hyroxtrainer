#!/usr/bin/env bash
# Design system guard: screens use tokens from DesignSystem/Theme.swift.
# Fails on fixed font sizes, raw corner radii, ad hoc springs, raw colours,
# heavy/black weights and off-grid spacing in AppFeature. Mark deliberate
# artwork with a "fixed art" comment on the same line.
set -euo pipefail
cd "$(dirname "$0")/../ios"
files=(Packages/HyroxKit/Sources/AppFeature/*.swift WorkoutWidget/*.swift WatchApp/*.swift)
fail=0
check() {
  local label=$1 pattern=$2
  local hits
  hits=$(grep -nE "$pattern" "${files[@]}" | grep -v "fixed art" | grep -vE '^[^:]+:[0-9]+:\s*//' | grep -vE 'HKUnit|\.value\(' || true)
  if [[ -n "$hits" ]]; then
    echo "::error::$label (use the design tokens)"; echo "$hits"; fail=1
  fi
}
check "Fixed font size" '\.font\(\.system\(size:'
check "Raw text style" '\.font\(\.(largeTitle|title|title2|title3|headline|body|callout|subheadline|footnote|caption|caption2)\b'
check "Text style with its own weight" '\.system\(\.[a-z]'
check "Retired type token" 'Typo\.(title2|title3|callout|captionStrong|caption2|micro|number(Hero|Medium|Small|Detail|Tiny))\b'
check "Wide type" '\.width\(\.expanded'
check "Medium, heavy or black weight" '([^t]\(weight: |, weight: |[wW]eight\()\.(medium|heavy|black)\b'
check "Bold outside the screen title" '\.bold\(\)|(weight: |[wW]eight\()\.bold\b'
check "Raw corner radius" 'cornerRadius: [0-9]'
check "Ad hoc spring or ease" '\.(spring|easeInOut|easeOut|easeIn)\('
check "Raw colour" 'Color\((red|hue|white):|#[0-9A-Fa-f]{6}'
check "Off-grid spacing" '(spacing: |\.padding\((\.[a-zA-Z]+, )?)([3-9]|1[0-9]|2[0-9]|3[0-9])\)'
check "Abbreviation in copy" '"[^"]*\b(RPE|HRV|bpm|BPM|/km|mins?)\b[^"]*"'
check "Training icon from SF Symbols (use Glyph)" '"(figure\.|dumbbell|bolt|leaf|flag\.checkered|moon|sportscourt|bicycle)[a-z0-9.]*"'
check "Sparkles" '"(sparkles?|wand\.and\.[a-z.]+|party\.popper)[a-z0-9.]*"'

python3 ../scripts/build-icons.py --check || fail=1
exit $fail
