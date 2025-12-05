#!/usr/bin/env bash

# Safe mode for bash scripts:
# -e: exit on error; -u: error on undefined variables; -o pipeline: fails on any failed piece
set -euo pipefail

########################################
# Locate project_root, scripts/, results/
########################################

# Resolve this script path robustly
THIS_FILE=$(readlink -f "$0" 2>/dev/null || python - "$0" << 'PY'
import os, sys
print(os.path.realpath(sys.argv[1]))
PY
)
SCRIPTS_SRC_DIR=$(dirname "$THIS_FILE")
SCRIPTS_DIR=$(dirname "$SCRIPTS_SRC_DIR")
PROJECT_ROOT=$(dirname "$SCRIPTS_DIR")

RESULTS_ROOT="${PROJECT_ROOT}/results"
GLOBAL_MEMO="${SCRIPTS_DIR}/memo.tsv"

########################################
# Detect current git repo
########################################

if ! REPO_ROOT=$(git -C "$(pwd)" rev-parse --show-toplevel 2>/dev/null); then
  echo "Error: not inside a git repository." >&2
  exit 1
fi

REPO_NAME=$(basename "$REPO_ROOT")

# Optional per-repo config
REPO_CONF="${REPO_ROOT}/.expqsub.conf"
if [[ -f "$REPO_CONF" ]]; then
  # shellcheck source=/dev/null
  source "$REPO_CONF"
fi

########################################
# Snapshot config (overridable in .expqsub.conf)
########################################

# Where to find the repo-local submit script; can override in .expqsub.conf
SUBMIT_SCRIPT="${SUBMIT_SCRIPT:-${REPO_ROOT}/.expqsub_submit}"

# Patterns to exclude from snapshots
EXCLUDE_PATTERNS_DEFAULT=(
  ".git"
  "__pycache__"
  ".mypy_cache"
  ".pytest_cache"
  "wandb"
  "outputs"
  ".idea"
  ".vscode"
)
if declare -p EXCLUDE_PATTERNS &>/dev/null; then
  SNAP_EXCLUDES=("${EXCLUDE_PATTERNS[@]}")
else
  SNAP_EXCLUDES=("${EXCLUDE_PATTERNS_DEFAULT[@]}")
fi

########################################
# Helpers
########################################

require_clean_worktree() {
  if [[ "${ALLOW_DIRTY:-0}" == "1" ]]; then
    echo "[WARN] Skipping clean-worktree check (ALLOW_DIRTY=1)"
    return 0
  fi

  if [[ -n "$(git -C "$REPO_ROOT" status --porcelain=v1 2>/dev/null)" ]]; then
    echo "Error: git working tree is not clean." >&2
    echo "Please commit or stash changes before submitting an experiment." >&2
    echo "Or run with ALLOW_DIRTY=1 if you really know what you're doing." >&2
    exit 1
  fi
}

make_snapshot_if_needed() {
  local repo_root="$1"
  local commit="$2"
  local git_dir="$3"
  local code_dir="$4"

  if [[ -f "$git_dir/.snapshot_ready" ]]; then
    echo "[INFO] Snapshot for ${REPO_NAME}@${commit} already exists at $code_dir"
    return 0
  fi

  echo "[INFO] Creating code snapshot for ${REPO_NAME}@${commit} at $code_dir"
  mkdir -p "$code_dir"

  local rsync_excludes=()
  for pat in "${SNAP_EXCLUDES[@]}"; do
    rsync_excludes+=( "--exclude=$pat" )
  done

  rsync -a "${rsync_excludes[@]}" "$repo_root/" "$code_dir/"

  echo "$commit" > "$git_dir/commit.txt"
  date +"%Y-%m-%d %H:%M:%S" > "$git_dir/snapshot_time.txt"
  echo "$REPO_NAME" > "$git_dir/repo_name.txt"
  touch "$git_dir/.snapshot_ready"
}

append_global_memo() {
  local memo_file="$1"
  local repo="$2"
  local exp="$3"
  local run="$4"
  local commit="$5"
  local timestamp="$6"
  local note="$7"

  mkdir -p "$(dirname "$memo_file")"
  echo -e "${repo}\t${exp}\t${run}\t${commit}\t${timestamp}\t${note}" >> "$memo_file"
}

########################################
# Parse args
########################################
# Usage:
#   expqsub EXP_NAME [RUN_NAME] [args...]
#   expqsub wsd_meta --config ...      # auto-run name
#   expqsub wsd_meta lr1e-3 --config   # explicit run name "lr1e-3"

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <EXP_NAME> [RUN_NAME] [args...]" >&2
  exit 1
fi

EXP_NAME="$1"
shift || true

RUN_NAME=""
EXTRA_ARGS=()

if [[ $# -gt 0 ]]; then
  case "$1" in
    -*|*=*)
      RUN_NAME=""    # will auto-generate
      EXTRA_ARGS=("$@")
      ;;
    *)
      RUN_NAME="$1"
      shift || true
      EXTRA_ARGS=("$@")
      ;;
  esac
fi

TIMESTAMP=$(date +"%Y%m%d-%H%M%S")
if [[ -z "$RUN_NAME" ]]; then
  RUN_NAME="run-${TIMESTAMP}"
fi

########################################
# Main logic: snapshot + memo
########################################

cd "$REPO_ROOT"

require_clean_worktree

COMMIT_HASH=$(git rev-parse HEAD)
SHORT_COMMIT=${COMMIT_HASH:0:10}

REPO_RESULTS_ROOT="${RESULTS_ROOT}/${REPO_NAME}"
GIT_DIR="${REPO_RESULTS_ROOT}/${SHORT_COMMIT}"
CODE_DIR="${GIT_DIR}/code"
EXP_DIR="${GIT_DIR}/${EXP_NAME}"
RUN_DIR="${EXP_DIR}/${RUN_NAME}"

mkdir -p "$RUN_DIR"

make_snapshot_if_needed "$REPO_ROOT" "$COMMIT_HASH" "$GIT_DIR" "$CODE_DIR"

NOTE="${EXP_NAME}/${RUN_NAME} ${EXTRA_ARGS[*]:-}"
append_global_memo "$GLOBAL_MEMO" "$REPO_NAME" "$EXP_NAME" "$RUN_NAME" "$COMMIT_HASH" "$TIMESTAMP" "$NOTE"

echo "[INFO] Project root:     $PROJECT_ROOT"
echo "[INFO] Repo:             $REPO_NAME"
echo "[INFO] Repo root:        $REPO_ROOT"
echo "[INFO] Commit:           $COMMIT_HASH"
echo "[INFO] Results root:     $RESULTS_ROOT"
echo "[INFO] Git dir:          $GIT_DIR"
echo "[INFO] Code snapshot:    $CODE_DIR"
echo "[INFO] Experiment:       $EXP_NAME"
echo "[INFO] Run:              $RUN_NAME"
echo "[INFO] Run dir:          $RUN_DIR"
echo "[INFO] Global memo:      $GLOBAL_MEMO"

if [[ ! -x "$SUBMIT_SCRIPT" ]]; then
  echo "Error: submit script not found or not executable: $SUBMIT_SCRIPT" >&2
  echo "Create it (and make it executable) in your repo, e.g.:" >&2
  echo "  $SUBMIT_SCRIPT" >&2
  exit 1
fi

########################################
# Call repo-local submit script
########################################
# We pass all metadata as env vars; EXTRA_ARGS as positional args.

export PROJECT_ROOT
export SCRIPTS_DIR
export RESULTS_ROOT
export GLOBAL_MEMO

export REPO_ROOT
export REPO_NAME
export COMMIT_HASH
export SHORT_COMMIT

export EXP_NAME
export RUN_NAME
export EXP_DIR
export RUN_DIR
export CODE_DIR
export TIMESTAMP

# Repo script decides how to construct qsub and how to use EXTRA_ARGS
"$SUBMIT_SCRIPT" "${EXTRA_ARGS[@]}"
