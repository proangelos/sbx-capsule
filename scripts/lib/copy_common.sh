# Shared helpers for make copy-out and make copy-in. Sourced via all.sh, not executed.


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
