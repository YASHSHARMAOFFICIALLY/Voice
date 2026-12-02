#!/usr/bin/env bash
# Lints the repo. Warnings are errors.
set -euo pipefail
cd "$(dirname "$0")/.."

swiftlint lint --strict --quiet
