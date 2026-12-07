#!/bin/zsh
# Launch the Metal build of OpenMW with the user's full mod list + Spidertron,
# skipping the menu and chargen (default player from newplayerdef.ESP), in Balmora.
cd "$(dirname "$0")"
OPENMW=/Users/hailey/Developer/openmw/build-metal/OpenMW.app/Contents/MacOS/openmw
exec "$OPENMW" \
    --config "$PWD/test-mods" \
    --skip-menu \
    --start "Balmora" \
    "$@"
