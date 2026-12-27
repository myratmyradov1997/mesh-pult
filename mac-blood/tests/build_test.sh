#!/usr/bin/env bash
# Проверочная сборка: тот же код с флагом PULT_TEST и той же программой mesh.
set -euo pipefail
cd "$(dirname "$0")/.."
A=build/test/MeshPult.app/Contents
mkdir -p "$A/MacOS"
swiftc -D PULT_TEST -target arm64-apple-macos15.0 main.swift screens.swift tests/script.swift -o "$A/MacOS/MeshPult" -framework AppKit
cp build/MeshPult.app/Contents/MacOS/mesh "$A/MacOS/"
cp Info.plist "$A/"
