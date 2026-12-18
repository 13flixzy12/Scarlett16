#!/usr/bin/env bash
# Assembles the project's site into _site/ for Cloudflare Pages: the pages from site/ and the README's pictures from
# docs/assets (kept in one place) under assets/img. Cloudflare Pages runs it with the build command
# "bash scripts/build-site.sh" and publishes _site. Locally (Git Bash): bash scripts/build-site.sh, then serve _site.
set -euo pipefail
cd "$(dirname "$0")/.."
rm -rf _site
mkdir -p _site/assets/img
cp -r site/. _site/
cp docs/assets/*.svg docs/assets/*.png _site/assets/img/
echo "site: $(find _site -type f | wc -l) files in _site"
