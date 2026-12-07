#!/bin/zsh
# Launch a vanilla + Spidertron test instance, skipping the menu and chargen,
# starting in central Grazelands (exterior cell 10,10).
cd "$(dirname "$0")"
# The sit animation lives in animations/xbase_anim/, which needs additional anim sources.
# (OpenMW rewrites settings.cfg on exit, so make sure the line is present each launch.)
cfg=test/settings.cfg
sed -i '' '/use additional anim sources/d' "$cfg" 2>/dev/null
if grep -q '^\[Game\]' "$cfg" 2>/dev/null; then
    sed -i '' 's/^\[Game\]$/[Game]\
use additional anim sources = true/' "$cfg"
else
    printf '\n[Game]\nuse additional anim sources = true\n' >> "$cfg"
fi
exec /Applications/OpenMW.app/Contents/MacOS/openmw \
    --config "$PWD/test" \
    --skip-menu \
    --start "10,10" \
    "$@"
