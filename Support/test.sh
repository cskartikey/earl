#!/bin/sh
# `swift test` for Command Line Tools without Xcode (Swift Testing isn't on the default path).
F=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
exec swift test -Xswiftc -F"$F" -Xlinker -F"$F" -Xlinker -rpath -Xlinker "$F" "$@"
