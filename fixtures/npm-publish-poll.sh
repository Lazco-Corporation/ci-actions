#!/usr/bin/env bash
# Exercise the real publish path without sending a package or waiting on a registry.
set -euo pipefail

scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export PACKAGE_DIR=fixtures/npm-package PACKAGE_MANAGER=npm NPM_TOKEN=fixture PROVENANCE=false
export GITHUB_OUTPUT="$scratch/output" GITHUB_STEP_SUMMARY="$scratch/summary"
version=$(jq -r .version "$PACKAGE_DIR/package.json")

npm() {
  case "$1" in
    --version) echo fixture ;;
    view) echo E404 >&2; return 1 ;;
    pack) tar -czf "$3/package.tgz" package.json index.js ;;
    publish) echo publish >> "$scratch/publishes" ;;
    *) exit 1 ;;
  esac
}

curl() {
  grep -q 'Authorization: Bearer fixture' || return 1
  echo read >> "$scratch/reads"
  if [ "$ready" = never ]; then
    return 22
  elif [ "$waited" -ge "$ready" ]; then
    jq -n --arg tag "$DIST_TAG" --arg version "$version" '{($tag): $version}'
  else
    echo '{}'
  fi
}

sleep() {
  echo "$1" >> "$scratch/delays"
  waited=$((waited + $1))
  SECONDS=$((SECONDS + $1))
}

check_poll() {
  local ready=$1 waited=0
  : > "$scratch/reads"
  : > "$scratch/publishes"
  : > "$scratch/delays"
  : > "$GITHUB_OUTPUT"
  : > "$GITHUB_STEP_SUMMARY"
  export REGISTRY=https://registry.invalid DRY_RUN=false
  # Source in a subshell so the action can exit and clean up its own files.
  ( source npm-publish/npm-publish.sh ) > "$scratch/log"
  grep -qx 'result=published' "$scratch/output"
  test "$(wc -l < "$scratch/publishes")" -eq 1
  test "$(wc -l < "$scratch/reads")" -eq "$(( $(wc -l < "$scratch/delays") + 1 ))"
  awk '$1 > 12 || $1 <= 0 {exit 1}' "$scratch/delays"
  if [ "$ready" = never ]; then
    grep -q '::warning title=npm dist-tag unconfirmed' "$scratch/log"
    ! grep -q 'is live' "$scratch/log" || return 1
  else
    grep -q 'is live' "$scratch/log"
    ! grep -q '::warning' "$scratch/log" || return 1
  fi
}

check_poll 0
test ! -s "$scratch/delays"
DIST_TAG=next check_poll 157
test "$(awk '{s+=$1} END {print s}' "$scratch/delays")" -eq 165
check_poll never
awk '{s+=$1} END {exit !(s >= 375 && s <= 381)}' "$scratch/delays"
echo 'Immediate, delayed and unconfirmed dist-tags passed.'
