#!/bin/bash
# Compile et lance le contrôle des soldes (dev/check-soldes/main.swift) sur les fichiers donnés.
# Ne touche ni à l'app installée ni à data.json. Exemple d'appel en tête de main.swift.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$(mktemp -d)/check-soldes"
swiftc -swift-version 5 -target arm64-apple-macosx14.0 -sdk "$(xcrun --show-sdk-path)" -module-name Tiroflan \
  dev/check-soldes/main.swift Sources/Tiroflan/Models.swift Sources/Tiroflan/Balances.swift \
  Sources/Tiroflan/Invoices.swift Sources/Tiroflan/Theme.swift -o "$OUT"
"$OUT" "$@"
