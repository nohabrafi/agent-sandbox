#!/usr/bin/env bash
# agent-sandbox - run an agent like Claude Code in a disposable, hardened Docker container
set -euo pipefail

IMAGE="${ABOX_IMAGE:-abox:dev}"
CONFIG_VOLUME="${ABOX_VOLUME:-claude-config}"

usage() {
  cat <<'USAGE'
Usage:
  abox [--rw] [--new] [--no-git] <repo> [<repo>...]   start the agent with these repos mounted
  abox ls                                  list running abox containers
  abox sh <name>                           open a shell in a running container

Options:
  --rw     mount the repos writable (default: read-only)
  --new    start a new session (default: choose one to resume)
  --no-git start a session in a directory that doesn't contain .git

The first repo is the working directory; its sessions and memory are used.
USAGE
}

die() { echo "abox: $*" >&2; exit 1; }

# --- subcommands --------------------------------------------------------
case "${1:-}" in
  ""|-h|--help) usage; exit 0 ;;
  ls) exec docker ps --filter label=abox \
        --format 'table {{.Names}}\t{{.Status}}\t{{.Label "abox.repos"}}' ;;
  sh) [[ -n "${2:-}" ]] || die "usage: abox sh <name>"
      exec docker exec -it "$2" bash ;;
esac

# --- options and repo arguments ----------------------------------------
readonly_opt=",readonly"
claude_cmd=(claude --resume)
repos=()
with_git=1

while [[ $# -gt 0 ]]; do
  case "$1" in
    --rw)  readonly_opt=""; shift ;;
    --new) claude_cmd=(claude); shift ;;
    --no-git) with_git=0; shift ;;
    -h|--help) usage; exit 0 ;;
    -*)    die "unknown option: $1" ;;
    *)     repos+=("$1"); shift ;;
  esac
done

[[ ${#repos[@]} -gt 0 ]] || die "no repo given (see abox --help)"

# --- one --mount per repo, at /workspaces/<folder name> -----------------
mounts=()
names=()
for repo in "${repos[@]}"; do
  [[ -d "$repo" ]] || die "not a directory: $repo"
  [[  $with_git -eq 0 || -e "$repo/.git" ]] || die "not a git repository: $repo"
  path="$(realpath "$repo")"
  name="$(basename "$path")"
  for seen in "${names[@]}"; do
    [[ "$seen" != "$name" ]] || die "two repos are both named '$name'"
  done
  names+=("$name")
  mounts+=(--mount "type=bind,src=$path,dst=/workspaces/$name$readonly_opt")
done

# --- unique container name: abox-<repo>, then abox-<repo>-2, -3, ... ----
base="abox-$(printf '%s' "${names[0]}" | tr -c 'a-zA-Z0-9_.-' '-')"
container="$base"
i=2
while docker container inspect "$container" >/dev/null 2>&1; do
  container="$base-$i"
  i=$((i + 1))
done

# --- start it -----------------------------------------------------------
exec docker run --rm -it \
  --name "$container" \
  --label abox=1 \
  --label "abox.repos=${names[*]}" \
  --init --cap-drop=ALL --security-opt no-new-privileges \
  --pids-limit 256 --memory 4g --memory-swap 4g \
  --read-only --tmpfs /tmp \
  "${mounts[@]}" \
  -v "$CONFIG_VOLUME:/home/node/.claude" \
  -w "/workspaces/${names[0]}" \
  "$IMAGE" "${claude_cmd[@]}"