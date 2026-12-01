#!/usr/bin/env bash
# Copy the Go golden JSON (the API contract) into the Flutter test fixtures.
set -euo pipefail
cd "$(dirname "$0")/.."
cp ../backend/mobilebridge/testdata/*.json test/fixtures/
