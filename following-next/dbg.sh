#!/bin/zsh
# Debug copies: sends one command to the app in the simulator (App/DebugHooks.swift). ./dbg.sh state
D=$(xcrun simctl get_app_container "${DEVICE:-iPhone 17}" com.arjankahlon.following data)/Documents
mkdir -p "$D"; rm -f "$D/cmd.out"; print -r -- "$*" > "$D/cmd.tmp"; mv "$D/cmd.tmp" "$D/cmd.txt"
for i in {1..80}; do [[ -f "$D/cmd.out" ]] && { cat "$D/cmd.out"; echo; exit 0; }; sleep 0.25; done; echo "no answer"
