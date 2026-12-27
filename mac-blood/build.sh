#!/usr/bin/env bash
# Собрать «Пульт МЭШ» 2 (Swift + Blood) в build/MeshPult.app.
# Нужны Xcode Command Line Tools, Blood 0.0.25 и клиент журнала https://github.com/myratmyradov1997/mesh-blood
# Папка клиента: переменная MESH_BLOOD, иначе mesh-blood рядом с репозиторием.
set -euo pipefail
cd "$(dirname "$0")"
BLOOD_SRC="$(./find_mesh_blood.sh)"
export PATH="$HOME/.blood/bin:$PATH"

A=build/MeshPult.app/Contents
rm -rf build
mkdir -p "$A/MacOS" "$A/Resources"
# -target: без него сборка требует macOS новее установленной; программа на Blood тоже собирается под 15.0
swiftc -O -target arm64-apple-macos15.0 main.swift screens.swift -o "$A/MacOS/MeshPult" -framework AppKit &
swift_job=$!
(cd "$BLOOD_SRC" && blood build --release -o "$OLDPWD/$A/MacOS/mesh")
wait "$swift_job"
cp Info.plist "$A/"
cp AppIcon.icns "$A/Resources/"
codesign --force -s - "$A/MacOS/mesh"
codesign --force -s - build/MeshPult.app
codesign --verify --strict build/MeshPult.app
du -sh build/MeshPult.app
