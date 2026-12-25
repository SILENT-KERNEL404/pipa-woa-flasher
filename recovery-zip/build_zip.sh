#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
OUT="${1:-../dist/Pipa-WinInstaller.zip}"
mkdir -p "$(dirname "$OUT")"
sh -n META-INF/com/google/android/update-binary
chmod 0755 META-INF/com/google/android/update-binary
rm -f "$OUT"
zip -r9 "$OUT" META-INF pipa_woa.conf.example
echo "Built $OUT"
