#!/bin/zsh
# Relaunches the debug copy and prints how long each request and the first screen took. ./times.sh [seconds]
D=${DEVICE:-iPhone 17}; S=${1:-12}
xcrun simctl terminate $D com.arjankahlon.following 2>/dev/null; sleep 1
xcrun simctl launch $D com.arjankahlon.following; sleep $S
xcrun simctl spawn $D log show --last ${S}s --style compact --predicate 'process == "Following" AND eventMessage CONTAINS "[following]"' 2>/dev/null | sed -E 's/^[0-9-]+ ([0-9:.]+) .*\[following\]/\1/' | cut -c1-200
