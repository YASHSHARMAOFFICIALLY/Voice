#!/usr/bin/env bash
# Installs build tools if missing and generates Voice.xcodeproj from project.yml.
set -euo pipefail
cd "$(dirname "$0")/.."

install_if_missing() {
  if ! command -v "$1" >/dev/null 2>&1; then
    if ! command -v brew >/dev/null 2>&1; then
      echo "error: $1 is missing and Homebrew is not installed (https://brew.sh)" >&2
      exit 1
    fi
    brew install "$1"
  fi
}

install_if_missing xcodegen
install_if_missing swiftlint
xcodegen generate
