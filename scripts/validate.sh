#!/usr/bin/env bash
# validate.sh -- the app checks every pull request must pass: the analyzer,
# the Dart tests and the Android lock check. CI runs this file.
#
#   ./scripts/validate.sh        # from anywhere; needs Flutter 3.50 on PATH
#                                # (tool/install_flutter.sh prints where)
set -euo pipefail

# Print a step title; in GitHub Actions it also folds the step's log.
log_group_is_open=false
start_step() {
  local step_title="$1"
  if [ -n "${GITHUB_ACTIONS:-}" ]; then
    if [ "$log_group_is_open" = true ]; then
      echo "::endgroup::"
    fi
    echo "::group::${step_title}"
    log_group_is_open=true
  else
    echo
    echo "=== ${step_title}"
  fi
}

check_and_test() {
  start_step "Analyze and test"
  flutter pub get --enforce-lockfile
  flutter analyze
  flutter test
}

check_android_libraries_match_lock_file() {
  start_step "Android libraries match the lock file"
  # Fails when a shipped library no longer matches android/app/gradle.lockfile,
  # so the security scan's list stays true and the release build does not break.
  flutter build apk --config-only
  (cd android && ./gradlew -q :app:checkLockedLibraries)
}

main() {
  cd "$(dirname "$0")/.."
  if [ -n "${GITHUB_ACTIONS:-}" ]; then
    # The checkout belongs to another user than the container's root.
    git config --global --add safe.directory '*'
  fi

  check_and_test
  check_android_libraries_match_lock_file
  if [ "$log_group_is_open" = true ]; then
    echo "::endgroup::"
  fi
  echo "All checks passed."
}

main "$@"
