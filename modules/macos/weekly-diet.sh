#!/usr/bin/env bash

set -euo pipefail

DRY_RUN=0
INCLUDE_WORKSPACE=0
DERIVED_DATA_DAYS=14
WORKSPACE_DAYS=30

usage() {
  cat <<'EOF'
Usage: weekly-diet [--dry-run] [--workspace] [--derived-data-days N] [--workspace-days N]

Default mode (used by launchd weekly):
  - mise prune -y && mise cache clear
  - Remove Xcode DerivedData subdirectories older than --derived-data-days (default: 14)
  - xcrun simctl delete unavailable

With --workspace (manual opt-in):
  - Remove stale build caches older than --workspace-days (default: 30) in ~/Workspace:
    Rust target/, SwiftPM .build/, Unity Library/, Godot .godot/, local DerivedData
  - Directories holding files tracked by Git are kept
EOF
}

while (($# > 0)); do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --workspace)
      INCLUDE_WORKSPACE=1
      shift
      ;;
    --derived-data-days)
      DERIVED_DATA_DAYS="$2"
      shift 2
      ;;
    --workspace-days)
      WORKSPACE_DAYS="$2"
      shift 2
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      printf 'Unknown option: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

run_cmd() {
  if ((DRY_RUN)); then
    printf '[dry-run]'
    printf ' %q' "$@"
    printf '\n'
    return 0
  fi
  "$@"
}

remove_dir() {
  local target="$1"
  if [[ ! -d "$target" ]]; then
    return 0
  fi
  run_cmd rm -rf -- "$target"
}

clean_mise() {
  local mise_bin="$HOME/.local/bin/mise"
  if [[ ! -x "$mise_bin" ]]; then
    if command -v mise >/dev/null 2>&1; then
      mise_bin="$(command -v mise)"
    else
      return 0
    fi
  fi

  run_cmd "$mise_bin" prune -y
  run_cmd "$mise_bin" cache clear
}

clean_derived_data() {
  local dd_root="$HOME/Library/Developer/Xcode/DerivedData"
  if [[ ! -d "$dd_root" ]]; then
    return 0
  fi

  local dir
  while IFS= read -r -d '' dir; do
    remove_dir "$dir"
  done < <(find "$dd_root" -mindepth 1 -maxdepth 1 -type d -mtime "+$DERIVED_DATA_DAYS" -print0 2>/dev/null)
}

clean_simulators() {
  if ! command -v xcrun >/dev/null 2>&1; then
    return 0
  fi
  if ! xcrun --find simctl >/dev/null 2>&1; then
    return 0
  fi
  run_cmd xcrun simctl delete unavailable
}

is_build_cache() {
  local dir="$1" parent
  parent="$(dirname -- "$dir")"
  case "$(basename -- "$dir")" in
    target) [[ -f "$parent/Cargo.toml" ]] ;;
    .build) [[ -f "$parent/Package.swift" ]] ;;
    Library) [[ -d "$parent/ProjectSettings" ]] ;;
    .godot) [[ -f "$parent/project.godot" ]] ;;
    DerivedData) return 0 ;;
    *) return 1 ;;
  esac
}

has_tracked_files() {
  [[ -n "$(git -C "$1" ls-files -- . 2>/dev/null)" ]]
}

clean_workspace_caches() {
  local ws_root="$HOME/Workspace"
  if [[ ! -d "$ws_root" ]]; then
    return 0
  fi

  local dir
  while IFS= read -r -d '' dir; do
    if is_build_cache "$dir" && ! has_tracked_files "$dir"; then
      remove_dir "$dir"
    fi
  done < <(
    find "$ws_root" -maxdepth 5 -type d \
      \( -name "target" -o -name ".build" -o -name "Library" -o -name ".godot" -o -name "DerivedData" \) \
      -mtime "+$WORKSPACE_DAYS" -prune -print0 2>/dev/null
  )
}

clean_mise
clean_derived_data
clean_simulators

if ((INCLUDE_WORKSPACE)); then
  clean_workspace_caches
fi
