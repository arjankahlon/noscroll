#!/bin/zsh
# The debug copy's own log for the last N seconds. ./log.sh 30
xcrun simctl spawn ${DEVICE:-iPhone 17} log show --last ${1:-30}s --style compact --predicate 'process == "Following" AND eventMessage CONTAINS "[following]"' 2>/dev/null | sed -E '1d;s/^[0-9-]+ ([0-9:.]+) .*\[following\]/\1/' | cut -c1-220
