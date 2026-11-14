#!/bin/sh
# Xcode Cloud: läuft direkt nach dem Klonen. Config/Local.xcconfig (Team-ID) ist
# nicht eingecheckt und entsteht deshalb hier; CI_TEAM_ID setzt Xcode Cloud selbst.
set -e

cat > "$CI_PRIMARY_REPOSITORY_PATH/Config/Local.xcconfig" <<XCCONFIG
DEVELOPMENT_TEAM = ${CI_TEAM_ID}
XCCONFIG
