#!/usr/bin/env bash
# copy -- take a file or folder out of a sandbox, without the VM's help.
#
# Usage: scripts/commands/copy.sh <n> <FROM> [BIG] [YES]
#   (or: make copy N=<n> FROM=<path> [BIG=1] [YES=1])
#   FROM   the file or folder to copy, relative to the sandbox's root (its own
#          folder): FROM=docs, FROM=api/src. Not a path on the host, and not a
#          clone's branch.
#   BIG=1  skip the "this is big" question (over 5,000 files or 500 MB).
#   YES=1  don't ask before stopping the sandbox's VM (needed without a
#          terminal). It does not skip the big question.
#
# The copy is a snapshot of what's there: the sandbox keeps its files, and a
# copy doesn't save the sandbox's work (uncommitted changes in its clones
# still block make destroy; FORCE=1 once you're sure). Everything is checked
# before anything changes -- FROM (relative, no '..', no symlink, no .git),
# the destination ($TOOL_ROOT/.copies, outside every existing sandbox
# folder), the size, and the sandbox's .vscode -- then the sandbox is
# quiesced like make destroy (its own VM stopped, any other running VM that
# can write it refused), the copy is built in a .staging.* folder the VM
# can't see (links never followed; .git folders, symlinks, FIFOs, sockets
# and devices are skipped and listed), and only while the sandbox is still
# quiesced is it renamed to $TOOL_ROOT/.copies/<folder>/<YYYYmmdd-HHMMSS>/.
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/../lib/all.sh"

# FROM, BIG and YES may come positionally (scripts/commands/copy.sh N FROM BIG YES)
# or through the environment (make copy exports every TARGET_VARS variable).
n="${1:-}" FROM="${2:-${FROM:-}}" BIG="${3:-${BIG:-}}" YES="${4:-${YES:-}}"
[[ -n "$n" && -n "$FROM" ]] || die "usage: make copy N=<sandbox number> FROM=<path in the sandbox> [BIG=1] [YES=1]"
validate_config
sandbox_dir="$(find_sandbox_dir "$n")"

# vm_status_of <sandbox_dir>  -- prints the status of the sandbox's own VM,
# empty when it has none. Dies if sbx can't be asked (a missing answer must
# not read as "no VM").
vm_status_of() {
  local dir="$1" name rc=0 vms
  name="$(sandbox_vm "$dir")" || rc=$?
  if (( rc == 2 )); then
    die "couldn't ask sbx for this sandbox's VM -- check sbx works (sbx diagnose), then try again"
  fi
  if [[ -n "$name" ]]; then
    vms="$(tool_vms)" || die "couldn't ask sbx for the VM list -- check sbx works (sbx diagnose), then try again"
    awk -F'\t' -v name="$name" '$1 == name { print $2; exit }' <<< "$vms"
  fi
}

# human_bytes <n>  -- <n> bytes as a short size (512B, 1.2K, 3.4M, 4.5G).
human_bytes() {
  local b="$1"
  if (( b >= 1073741824 )); then
    awk -v b="$b" 'BEGIN { printf "%.1fG", b / 1073741824 }'
  elif (( b >= 1048576 )); then
    awk -v b="$b" 'BEGIN { printf "%.1fM", b / 1048576 }'
  elif (( b >= 1024 )); then
    awk -v b="$b" 'BEGIN { printf "%.1fK", b / 1024 }'
  else
    printf '%dB' "$b"
  fi
}

# file_stats <path>  -- "<count> <bytes>" for the regular files under <path>,
# find -P so a symlinked folder's contents aren't counted.
file_stats() {
  local p="$1" c s
  # wc pads piped counts with spaces on macOS; strip them so the guard below sees a bare number.
  c="$( { find -P "$p" -type f -print0 2> /dev/null || true; } | tr -cd '\0' | wc -c | tr -d '[:space:]' )"
  s="$( { find -P "$p" -type f -exec wc -c {} + 2> /dev/null || true; } | awk '$2 == "total" { next } { s += $1 } END { print s + 0 }' )"
  [[ "$c" =~ ^[0-9]+$ ]] || c=0
  [[ "$s" =~ ^[0-9]+$ ]] || s=0
  printf '%s %s' "$c" "$s"
}

# --- validate everything first, then act ---------------------------------
# FROM is relative to the sandbox's root; "docs/" and "docs" mean the same.
while [[ "$FROM" == */ ]]; do FROM="${FROM%/}"; done
[[ -n "$FROM" ]] || die "usage: make copy N=<sandbox number> FROM=<path in the sandbox> [BIG=1] [YES=1]"
src="$sandbox_dir/$FROM"

PROBLEMS=()
dotdot=0
case "$FROM" in
  ..|../*|*/..|*/../*) dotdot=1 ;;
esac
if [[ "$FROM" == /* || $dotdot -eq 1 ]]; then
  PROBLEMS+=("FROM must be a path inside the sandbox, relative to its root -- no leading '/' and no '..' (got: $(safe_text "$FROM"))")
fi
if [[ "$FROM" == .git || "$FROM" == */.git ]]; then
  PROBLEMS+=("FROM is a .git folder -- commits move with make export or make push, not make copy")
elif [[ "$FROM" == .git/* || "$FROM" == */.git/* ]]; then
  PROBLEMS+=("FROM is inside a .git folder -- commits move with make export or make push, not make copy")
fi
if [[ "$FROM" != /* && $dotdot -eq 0 ]]; then
  if has_symlink_under "$sandbox_dir" "$FROM"; then
    PROBLEMS+=("FROM crosses a symlink -- the file may live outside the sandbox; copy what the link points at, by naming that path")
  elif [[ ! -e "$src" && ! -L "$src" ]]; then
    PROBLEMS+=("FROM doesn't exist in the sandbox: $(safe_text "$FROM")")
  elif [[ -L "$src" ]]; then
    : # a symlink endpoint is already listed above
  elif [[ ! -d "$src" && ! -f "$src" ]]; then
    PROBLEMS+=("FROM isn't a regular file or a folder (a symlink, FIFO, socket or device?) -- name the file or folder you want")
  fi
fi

copies_dir="$TOOL_ROOT/.copies"
if [[ -L "$copies_dir" ]]; then
  PROBLEMS+=(".copies in the tool folder ($copies_dir) is a symlink -- copies go in a real folder; remove it")
elif [[ -e "$copies_dir" && ! -d "$copies_dir" ]]; then
  PROBLEMS+=(".copies in the tool folder ($copies_dir) exists but isn't a folder -- remove it")
fi
if in_sandbox_folder "$copies_dir"; then
  PROBLEMS+=(".copies ($copies_dir) is inside a sandbox folder, which its VM can write -- move the tool's checkout out of your sandbox folders")
fi

vscode_dir_problems "$sandbox_dir"

report_problems "can't copy from sandbox $n:"

# --- the size question, before the VM is stopped -------------------------
read -r count bytes < <(file_stats "$src") || true
if (( count > 5000 || bytes > 500 * 1024 * 1024 )) && [[ "$BIG" != 1 ]]; then
  echo "That's $count files, $(human_bytes "$bytes") in total."
  # Content bytes per first-level subfolder, one find+wc pass (du would
  # count blocks, not file sizes, and disagree with the total above).
  subdirs=()
  while IFS=$'\t' read -r k f; do
    [[ -n "$f" ]] && subdirs+=("$(human_bytes "$k")  $f")
  done < <(find -P "$src" -mindepth 2 -type f -exec wc -c {} + 2> /dev/null | SRC_PREFIX="$src/" awk '
      BEGIN { prefix = ENVIRON["SRC_PREFIX"] }
      $2 == "total" { next }
      { size = $1; sub(/^[[:space:]]*[0-9]+[[:space:]]/, ""); split(substr($0, length(prefix) + 1), p, "/"); sum[p[1]] += size }
      END { for (d in sum) printf "%d\t%s\n", sum[d], d }' | sort -rn | head -3)
  if (( ${#subdirs[@]} > 0 )); then
    echo "The biggest subfolders:"
    for line in "${subdirs[@]}"; do
      printf '  %s\n' "$(safe_text "$line")"
    done
  fi
  if [[ ! -t 0 ]] && ! { : < /dev/tty; } 2> /dev/null; then
    die "no terminal to confirm in -- run it in one, or add BIG=1"
  fi
  read -r -p "Copy it anyway? [y/N] " answer < /dev/tty || answer=""
  if [[ "${answer,,}" != y && "${answer,,}" != yes ]]; then
    echo "Nothing was copied."
    exit 0
  fi
fi

# --- confirm before stopping the sandbox's VM, when it's running ---------
vm_status="$(vm_status_of "$sandbox_dir")"
if [[ -n "$vm_status" && "$vm_status" != "stopped" && "$YES" != 1 ]]; then
  echo "This stops sandbox $n's VM; the agent's session ends. Start it again with \`make run N=$n\`, or open it with \`make code N=$n\`."
  if [[ ! -t 0 ]] && ! { : < /dev/tty; } 2> /dev/null; then
    die "no terminal to confirm in -- run it in one, or add YES=1"
  fi
  read -r -p "Stop the VM and copy? [y/N] " answer < /dev/tty || answer=""
  if [[ "${answer,,}" != y && "${answer,,}" != yes ]]; then
    echo "Nothing was copied."
    exit 0
  fi
fi

# --- quiesce, copy, recheck, and move into place --------------------------
quiesce_sandbox "$sandbox_dir"
if has_symlink_under "$sandbox_dir" "$FROM"; then
  die "a symlink appeared under FROM while the copy was getting ready -- nothing was changed; run make copy again"
fi
staging="$(new_staging_dir "$SANDBOX_ROOT")"
trap 'rm -rf -- "$staging"' EXIT
base_name="$(basename -- "$(real_path "$src")")"
skipped="$(copy_out_of_sandbox "$src" "$staging/$base_name")" \
  || die "couldn't copy $(safe_text "$FROM") -- a file in it couldn't be read (left root-owned by the VM, or otherwise); nothing was kept"

# The walk took a moment: the VM may have been started in that time. A VM
# running on the folder while its files are renamed would break the copy, so
# ask sbx again, and only then move it into place.
vm_status="$(vm_status_of "$sandbox_dir")"
if [[ -n "$vm_status" && "$vm_status" != "stopped" ]]; then
  die "sandbox $n's VM is running again -- it was started while the copy was running; nothing was kept"
fi

dest_sandbox="$TOOL_ROOT/.copies/$(basename -- "$sandbox_dir")"
if [[ -L "$dest_sandbox" ]]; then
  die ".copies/$(basename -- "$sandbox_dir") is a symlink -- remove it; nothing was kept"
fi
mkdir -p -- "$dest_sandbox"
target="$dest_sandbox/$(date +%Y%m%d-%H%M%S)"
if [[ -e "$target" || -L "$target" ]]; then
  die "a copy at $target already exists -- wait a moment and try again; nothing was kept"
fi
mv -- "$staging" "$target" || die "couldn't move the copy to $target -- nothing was kept"

# --- summary ---------------------------------------------------------------
read -r count bytes < <(file_stats "$target/$base_name") || true
skipped_count=0
if [[ -n "$skipped" ]]; then
  skipped_count="$(wc -l <<< "$skipped")"
fi
echo "${C_GREEN}Copied $count file(s), $(human_bytes "$bytes"), from sandbox $n's $(safe_text "$FROM")${C_RESET}"
echo "  to $(safe_text "$target/$base_name")"
if (( skipped_count > 0 )); then
  echo "Skipped $skipped_count entries:"
  while IFS= read -r s; do
    printf '  %s\n' "$s"
  done <<< "$skipped"
fi
if [[ -n "${QUIESCE_STOPPED:-}" ]]; then
  echo "The VM was stopped; start the sandbox again with \`make run N=$n\`, or open it with \`make code N=$n\`."
fi
echo "Files in the sandbox are untrusted -- inspect them before running anything you copied."
echo "A copy doesn't save the sandbox's work: uncommitted changes in its clones still block make destroy (FORCE=1)."
