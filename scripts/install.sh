#!/bin/bash
# Open the same architecture-specific disk image linked from the README.
# Let the browser and macOS handle download verification and first launch.
set -euo pipefail
if [ "$(uname -s)" != Darwin ] || [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 14 ]; then
  echo "Arcadia requires macOS 14 or later." >&2
  exit 1
fi
asset=Arcadia-Intel.dmg
# Also reports Apple silicon in a shell running under Rosetta.
if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ]; then asset=Arcadia.dmg; fi
echo "Open $asset and drag Arcadia to Applications. Launch it there to receive future updates."
open "https://github.com/shepardxia/arcadia/releases/latest/download/$asset"
