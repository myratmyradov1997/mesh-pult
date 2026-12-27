#!/usr/bin/env bash
# Печатает папку с клиентом журнала mesh-blood.
here="$(cd "$(dirname "$0")" && pwd)"
for d in "${MESH_BLOOD:-}" "$here/../mesh-blood" "$here/../../mesh-blood" "$HOME/antigravity/mesh-blood"; do
  if [ -n "$d" ] && [ -f "$d/package.blood" ]; then (cd "$d" && pwd); exit 0; fi
done
echo "Не найден mesh-blood. Скачайте его рядом: git clone https://github.com/myratmyradov1997/mesh-blood" >&2
exit 1
