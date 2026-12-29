#!/usr/bin/env bash
# Render every docs/diagrams/*.d2 to a committed .svg (what GitHub and the docs
# hub display — no runtime dependency on d2).
#   nix develop -c ./scripts/render-diagrams.sh      (or `make diagrams`)
set -euo pipefail
cd "$(dirname "$0")/.."

shopt -s nullglob
sources=(docs/diagrams/*.d2)
if [ ${#sources[@]} -eq 0 ]; then
  echo "no docs/diagrams/*.d2 to render" >&2
  exit 1
fi

for src in "${sources[@]}"; do
  echo "render $src"
  d2 --layout=elk --theme=0 --dark-theme=200 "$src" "${src%.d2}.svg"
done
