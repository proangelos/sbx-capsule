#!/usr/bin/env bash
# copy-in -- bring a host file or folder into a sandbox, without the VM's help.
#
# Usage: scripts/commands/copy-in.sh <n> <FROM> [TO] [BIG] [YES]
#   (or: make copy-in N=<n> FROM=<host path> [TO=workspace-docs/imports] [BIG=1] [YES=1])
#   FROM   a host file or folder (absolute, or relative to the invocation
#          cwd). Must exist, be a regular file or folder, and not be a
#          symlink or inside a sandbox folder or .copies.
#   TO     a destination directory inside the sandbox (default
#          workspace-docs/imports). The import lands in
#          $TO/<YYYYmmdd-HHMMSS>/<basename of FROM> -- never overwriting.
#   BIG=1  skip the "this is big" question (over 5,000 files or 500 MB).
#   YES=1  don't ask before stopping the sandbox's VM.
#
# Everything is checked before anything changes, then the sandbox is
# quiesced, the copy is staged in a .staging.* folder the VM can't see,
# the VM is re-checked stopped, and only then moved into place.
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/../lib/all.sh"

n="${1:-}" FROM="${2:-${FROM:-}}" TO="${3:-${TO:-workspace-docs/imports}}" BIG="${4:-${BIG:-}}" YES="${5:-${YES:-}}"
[[ -n "$n" && -n "$FROM" ]] || die "usage: make copy-in N=<sandbox number> FROM=<host path> [TO=<path in the sandbox>] [BIG=1] [YES=1]"
validate_config
sandbox_dir="$(find_sandbox_dir "$n")"

# --- validate everything first, then act ---------------------------------
while [[ "$FROM" == */ && "$FROM" != "/" ]]; do FROM="${FROM%/}"; done
while [[ "$TO" == */ && "$TO" != "/" ]]; do TO="${TO%/}"; done

PROBLEMS=()

# FROM: absolutise lexically, then check existence/type, symlinks,
# sandbox/.copies containment (on real_path results), and basename.
from_abs="$(abs_path "$FROM")"
from_base="$(basename -- "$from_abs")"
if [[ -z "$from_base" || "$from_base" == "." || "$from_base" == ".." || "$from_abs" == "/" ]]; then
  PROBLEMS+=("FROM has no usable basename (a file or folder name to import as) -- got: $(safe_text "$FROM")")
fi
if [[ ! -e "$from_abs" && ! -L "$from_abs" ]]; then
  PROBLEMS+=("FROM doesn't exist on the host: $(safe_text "$FROM")")
elif has_symlink_component "$from_abs"; then
  PROBLEMS+=("FROM crosses a symlink -- name the real file or folder, not a link to it")
elif [[ ! -d "$from_abs" && ! -f "$from_abs" ]]; then
  PROBLEMS+=("FROM isn't a regular file or a folder (a symlink, FIFO, socket or device?) -- name the file or folder you want")
fi
if [[ "$from_base" == ".git" ]]; then
  PROBLEMS+=("FROM is a .git folder -- commits move with make export or make push, not make copy-in")
fi
from_real="$(real_path "$from_abs")"
if in_sandbox_folder "$from_real"; then
  PROBLEMS+=("FROM is inside a sandbox folder, which its VM can write -- copy it out of the sandbox first")
fi
copies_real="$(real_path "$TOOL_ROOT/.copies")"
if [[ "$from_real" == "$copies_real" || "$from_real" == "$copies_real"/* ]]; then
  PROBLEMS+=("FROM is under $TOOL_ROOT/.copies, the copy-out destination -- name a host file outside it")
fi

# TO: lexical rules mirroring copy-out's FROM, plus existing-component checks.
if [[ -z "$TO" || "$TO" == "." ]]; then
  PROBLEMS+=("TO must name a folder inside the sandbox, not the sandbox root itself (got: $(safe_text "$TO"))")
fi
case "$TO" in
  /*) PROBLEMS+=("TO must be a path inside the sandbox, relative to its root -- no leading '/' (got: $(safe_text "$TO"))") ;;
esac
case "$TO" in
  ..|../*|*/..|*/../*) PROBLEMS+=("TO must not contain '..' (got: $(safe_text "$TO"))") ;;
esac
case "$TO" in
  .git|.git/*|*/.git|*/.git/*) PROBLEMS+=("TO must not be or contain a .git folder (got: $(safe_text "$TO"))") ;;
esac
if [[ -n "$TO" && "$TO" != "." && "$TO" != /* ]]; then
  case "$TO" in
    ..|../*|*/..|*/../*) : ;;
    *) if has_symlink_under "$sandbox_dir" "$TO"; then
         PROBLEMS+=("TO crosses a symlink -- name a real folder inside the sandbox")
       else
         # An existing TO component that is a file (not a folder) also fails.
         _p="$sandbox_dir"
         IFS='/' read -r -a _parts <<< "$TO"
         for _part in "${_parts[@]}"; do
           [[ -n "$_part" ]] || continue
           _p="$_p/$_part"
           if [[ -e "$_p" && ! -d "$_p" && ! -L "$_p" ]]; then
             PROBLEMS+=("TO crosses a file, not a folder: $(safe_text "$_p")")
             break
           fi
           [[ -e "$_p" ]] || break
         done
       fi ;;
  esac
fi

report_problems "can't copy into sandbox $n:"

# --- the size question, before the VM is stopped -------------------------
read -r count bytes < <(file_stats "$from_abs") || true
if (( count > 5000 || bytes > 500 * 1024 * 1024 )) && [[ "$BIG" != 1 ]]; then
  echo "That's $count files, $(human_bytes "$bytes") in total."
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

# --- quiesce, stage, recheck, and move into place --------------------------
quiesce_sandbox "$sandbox_dir"
staging="$(new_staging_dir "$SANDBOX_ROOT")"
trap 'rm -rf -- "$staging"' EXIT
skipped="$(copy_into_sandbox "$from_abs" "$staging/$from_base")" \
  || die "couldn't copy $(safe_text "$FROM") -- a file in it couldn't be read; nothing was kept"

vm_status="$(vm_status_of "$sandbox_dir")"
if [[ -n "$vm_status" && "$vm_status" != "stopped" ]]; then
  die "sandbox $n's VM is running again -- it was started while the copy was running; nothing was kept"
fi

# Create the TO chain and timestamp sub-directory one component at a time,
# refusing any existing symlink or non-directory component.
dest="$sandbox_dir"
IFS='/' read -r -a _to_parts <<< "$TO"
for _part in "${_to_parts[@]}"; do
  [[ -n "$_part" ]] || continue
  dest="$dest/$_part"
  if [[ -L "$dest" ]]; then
    die "TO component $dest is a symlink -- nothing was kept"
  elif [[ -e "$dest" && ! -d "$dest" ]]; then
    die "TO component $dest isn't a folder -- nothing was kept"
  elif [[ ! -e "$dest" ]]; then
    mkdir -- "$dest" || die "couldn't create $dest -- nothing was kept"
  fi
done
target="$dest/$(date +%Y%m%d-%H%M%S)"
mkdir -- "$target" 2>/dev/null || die "a copy at $target already exists -- wait a moment and try again; nothing was kept"

# Re-check the VM is still stopped immediately before moving.
vm_status="$(vm_status_of "$sandbox_dir")"
if [[ -n "$vm_status" && "$vm_status" != "stopped" ]]; then
  die "sandbox $n's VM is running again -- it was started while the copy was running; nothing was kept"
fi
move_into_sandbox "$staging/$from_base" "$target" \
  || die "couldn't move the copy to $target/$from_base -- nothing was kept"

# --- summary ---------------------------------------------------------------
read -r count bytes < <(file_stats "$target/$from_base") || true
skipped_count=0
if [[ -n "$skipped" ]]; then
  skipped_count="$(wc -l <<< "$skipped")"
fi
echo "${C_GREEN}Copied $count file(s), $(human_bytes "$bytes"), into sandbox $n, from $(safe_text "$FROM")${C_RESET}"
echo "  to $(safe_text "$target/$from_base")"
if (( skipped_count > 0 )); then
  echo "Skipped $skipped_count entries:"
  while IFS= read -r s; do
    printf '  %s\n' "$s"
  done <<< "$skipped"
fi
if [[ -n "${QUIESCE_STOPPED:-}" ]]; then
  echo "The VM was stopped; start the sandbox again with \`make run N=$n\`, or open it with \`make code N=$n\`."
fi
echo "Imported files are host-trusted content the agent can read and run."
