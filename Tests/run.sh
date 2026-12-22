#!/bin/zsh
# PinchMouse – engine tests. Builds GestureEngine + synthetic hands and runs asserts. Exits 1 on failure.
set -e
cd "$(dirname "$0")/.."
swiftc -swift-version 5 Sources/Model.swift Sources/Config.swift Sources/Filters.swift Sources/Gestures.swift Tests/EngineTests.swift -o /tmp/pinchmouse-tests
/tmp/pinchmouse-tests
