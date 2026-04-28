#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/example"
flutter run "$@"
