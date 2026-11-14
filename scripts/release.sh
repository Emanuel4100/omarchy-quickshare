#!/usr/bin/env bash
# scripts/release.sh X.Y.Z: cut a release. Sets manifest.json's version, turns CHANGELOG.md's
# "Unreleased" section into "X.Y.Z — today", commits that as "vX.Y.Z: <summary>" and tags it.
# Pushing is left to you: git push && git push origin vX.Y.Z
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")/.."
die() { echo "release: $*" >&2; exit 1; }

version=${1:-}
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "usage: scripts/release.sh X.Y.Z [summary]"
summary=${2:-}
current=$(jq -r .version manifest.json)

[[ -z $(git status --porcelain) ]] || die "the working tree has uncommitted changes"
(( $(vercmp "$version" "$current") > 0 )) || die "$version isn't newer than $current"
git rev-parse -q --verify "refs/tags/v$version" >/dev/null && die "tag v$version already exists"
grep -q '^## Unreleased' CHANGELOG.md || die "CHANGELOG.md has no '## Unreleased' section"
[[ -n $(awk '/^## Unreleased/ {s = 1; next} /^## / {s = 0} s && /[^[:space:]]/' CHANGELOG.md) ]] ||
  die "CHANGELOG.md's Unreleased section is empty"
if [[ -z $summary ]]; then
  [[ -t 0 ]] || die "pass a one-line summary as the second argument"
  read -rp "One-line summary for the commit (vX.Y.Z: …): " summary
  [[ -n $summary ]] || die "a summary is needed"
fi

jq --arg v "$version" '.version = $v' manifest.json > manifest.json.tmp && mv manifest.json.tmp manifest.json
sed -i "s/^## Unreleased\$/## Unreleased\n\n## $version — $(date +%F)/" CHANGELOG.md
# The new Unreleased section starts empty.
awk 'BEGIN {skip = 0} /^## Unreleased$/ {print; print ""; skip = 1; next} skip && /^$/ {next} {skip = 0; print}' \
  CHANGELOG.md > CHANGELOG.md.tmp && mv CHANGELOG.md.tmp CHANGELOG.md

git add manifest.json CHANGELOG.md
git commit -q -m "v$version: $summary"
git tag -a "v$version" -m "v$version: $summary"
echo "Released v$version ($current → $version). Push it with:"
echo "  git push && git push origin v$version"
