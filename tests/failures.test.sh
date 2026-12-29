# Failure paths: each must exit non-zero, list every problem at once, and
# change nothing.

test_bad_env_lists_every_problem() {
  local before
  before="$(tree_state)"
  cat >> "$TOOL/.env" <<'EOF'
AGENT_GIT_PUSH=maybe
SBX_CREATE_FLAGS="--name x"
AGENT_INSTRUCTIONS=("fine" "  ")
EOF
  mk new
  assert_fails "make new with a bad .env"
  assert_contains "AGENT_GIT_PUSH" "AGENT_GIT_PUSH='maybe'"
  assert_contains "reserved flag" "--name"
  assert_contains "a blank instruction" "AGENT_INSTRUCTIONS[1] is empty"
  assert_contains "nothing changed" "Nothing was created or changed"
  assert_eq "tree unchanged" "$(tree_state)" "$before"
}

test_sbx_create_flags_must_be_flags() {
  local before
  before="$(tree_state)"
  echo 'SBX_CREATE_FLAGS="--cpus 4 /srv/someone --mount /a:/b --skills=readwrite"' >> "$TOOL/.env"
  mk new
  assert_fails "make new"
  assert_contains "a bare word" "'/srv/someone' isn't a flag"
  assert_contains "--mount" "--mount binds a host folder"
  assert_contains "--skills readwrite" "--skills readwrite lets the agent"
  assert_eq "tree unchanged" "$(tree_state)" "$before"
  # Control: flags with values, in both spellings, pass (a local kit must exist).
  mkdir "$TOOL/k"
  echo 'SBX_CREATE_FLAGS="--cpus 4 -m 8g --skills readonly -e FOO=1 --kit=./k"' >> "$TOOL/.env"
  mk new
  assert_ok "make new with only flags"
}

test_unknown_repo_and_missing_branch_together() {
  local before
  before="$(tree_state)"
  mk new WITH="nope api:no-such-branch"
  assert_fails "make new"
  assert_contains "unknown repo" "unknown repo 'nope'"
  assert_contains "missing branch" "no-such-branch"
  assert_eq "tree unchanged" "$(tree_state)" "$before"
}

test_destroy_keeps_unsaved_work() {
  mk new
  commit_in "$TOOL/1/api" "unpushed"
  echo change > "$TOOL/1/api/new-file"
  git -C "$TOOL/1/api" stash -q -u
  echo change2 > "$TOOL/1/api/other"
  local before
  before="$(tree_state)"
  mk destroy N=1
  assert_fails "make destroy with unsaved work"
  assert_contains "the commit" "1 commit(s) not on origin"
  assert_contains "the stash" "1 stash(es)"
  assert_contains "the change" "uncommitted change(s)"
  assert_contains "how to force" "FORCE=1"
  assert_eq "tree unchanged" "$(tree_state)" "$before"
  mk destroy N=1 FORCE=1
  assert_ok "FORCE=1 removes it"
  assert_missing "gone" "$TOOL/1"
}

test_push_needs_a_target() {
  mk new
  commit_in "$TOOL/1/api" "work"
  mk push N=1 REPO=api YES=1
  assert_fails "make push without PUSH_AS or AS"
  assert_contains "says what to do" "AS=<branch>"
}

test_push_as_must_not_be_the_source_branch() {
  mk new PUSH_AS=main
  assert_fails "make new PUSH_AS=main"
  assert_contains "says why" "source branch"
  assert_missing "nothing made" "$TOOL/1"
}

test_push_as_used_by_another_sandbox() {
  mk new PUSH_AS=feat/a
  mk new PUSH_AS=feat/a
  assert_fails "a second sandbox with the same PUSH_AS"
  assert_contains "names the other" "already used for api by sandbox 1"
  assert_missing "nothing made" "$TOOL/2"
}

test_unknown_sandbox_number() {
  mk destroy N=9
  assert_fails "make destroy of a sandbox that isn't there"
  assert_contains "says so" "no sandbox numbered 9"
}

# ---------- make export ----------

test_export_needs_a_valid_as() {
  mk new PUSH_AS=feat/x
  commit_in "$TOOL/1/api" "work"
  local before
  before="$(tree_state)"
  mk export N=1 REPO=api
  assert_fails "no AS"
  assert_contains "usage names AS" "AS=<branch>"
  mk export N=1 REPO=api AS="bad name"
  assert_fails "an invalid AS"
  assert_contains "says why" "isn't a valid branch name"
  mk export N=1 REPO=api AS=sandbox/1/elsewhere
  assert_fails "a sandbox/* AS"
  assert_contains "says why" "sandbox/* names belong to the sandbox clones"
  mk export N=1 REPO=api AS=main
  assert_fails "the source branch as AS"
  assert_contains "says why" "is its source branch in .env"
  assert_eq "tree unchanged by every refusal" "$(tree_state)" "$before"
}

test_export_refuses_a_checked_out_as() {
  mk new PUSH_AS=feat/x
  commit_in "$TOOL/1/api" "work"
  local before
  before="$(tree_state)"
  git -C "$SRC/api" switch -q -c local-branch
  mk export N=1 REPO=api AS=local-branch
  assert_fails "an AS checked out in the source checkout"
  assert_contains "says why" "checked out in its source checkout or one of its worktrees"
  git -C "$SRC/api" switch -q main
  git -C "$SRC/api" worktree add -q -b in-worktree "$T/wt"
  mk export N=1 REPO=api AS=in-worktree
  assert_fails "an AS checked out in a worktree"
  assert_contains "says why" "checked out in its source checkout or one of its worktrees"
  git -C "$SRC/api" worktree remove "$T/wt"
  assert_eq "tree unchanged" "$(tree_state)" "$before"
}

test_export_never_overwrites_a_diverged_as() {
  mk new PUSH_AS=feat/x
  commit_in "$TOOL/1/api" "agent work"
  # A local-only commit on AS, made without checking it out.
  local base tree
  base="$(git -C "$SRC/api" rev-parse main)"
  tree="$(git -C "$SRC/api" rev-parse 'main^{tree}')"
  git -C "$SRC/api" update-ref refs/heads/review/feat \
    "$(git -C "$SRC/api" commit-tree "$tree" -p "$base" -m 'local-only')"
  local tip before
  tip="$(git -C "$SRC/api" rev-parse refs/heads/review/feat)"
  before="$(tree_state)"
  mk export N=1 REPO=api AS=review/feat YES=1
  assert_contains "says why" "has commits the clone doesn't"
  assert_contains "never allowed" "overwriting it is never allowed"
  assert_eq "the diverged branch is unmoved" \
    "$(git -C "$SRC/api" rev-parse refs/heads/review/feat)" "$tip"
  assert_missing "nothing recorded" "$TOOL/.state/1/exported"
  assert_eq "tree unchanged" "$(tree_state)" "$before"
}

test_export_with_nothing_to_export() {
  mk new
  echo "uncommitted" > "$TOOL/1/api/draft.md"
  local before
  before="$(tree_state)"
  mk export N=1 REPO=api AS=review/x YES=1
  assert_ok "an export with nothing to export"
  assert_contains "the full note" \
    "api: no commits on sandbox/1/api beyond main -- nothing to export. The agent may have left its work uncommitted: ask it to commit (or set AGENT_INSTRUCTIONS in .env), or commit it yourself in make code N=1. make copy-out takes uncommitted files."
  assert_eq "no branch in the source checkout" \
    "$(git -C "$SRC/api" rev-parse -q --verify refs/heads/review/x 2>/dev/null)" ""
  assert_missing "nothing recorded" "$TOOL/.state/1/exported"
  assert_eq "tree unchanged" "$(tree_state)" "$before"
}

# make export's fetch into the source checkout must not write its FETCH_HEAD,
# which takes a git that understands `git fetch --no-write-fetch-head` -- so
# it refuses a git without the flag (the rest of the tool keeps its 2.23
# minimum). The flag is probed for, not version-checked.
test_export_refuses_git_without_no_write_fetch_head() {
  mk new PUSH_AS=feat/x
  commit_in "$TOOL/1/api" "work"
  local real
  real="$(command -v git)"
  # An older git: reports an older version and rejects the flag.
  # shellcheck disable=SC2016  # $1, $@ and the loop belong to the generated script
  printf '#!/bin/sh\n[ "$1" = --version ] && { echo "git version 2.28.0"; exit 0; }\nfor a in "$@"; do [ "$a" = --no-write-fetch-head ] && { echo "error: unknown option --no-write-fetch-head" >&2; exit 129; }; done\nexec "%s" "$@"\n' "$real" > "$T/bin/git"
  chmod +x "$T/bin/git"
  local before
  before="$(tree_state)"
  mk export N=1 REPO=api AS=review/x YES=1
  assert_fails "make export with a git without the flag"
  assert_contains "says why" "doesn't understand 'git fetch --no-write-fetch-head'"
  assert_eq "tree unchanged" "$(tree_state)" "$before"
}

# make copy-out's FROM checks all fire before anything is stopped or changed:
# a missing FROM, an absolute path, a '..', a path that isn't there, and
# the clone's .git.
test_copy_refuses_bad_from() {
  mk new
  local before
  before="$(tree_state)"
  mk copy-out N=1
  assert_fails "omitted FROM defaults to empty workspace-docs/exports"
  assert_contains "empty default warns" "is empty"
  rm -rf "$TOOL/1/workspace-docs/exports"
  mk copy-out N=1
  assert_fails "omitted FROM with no workspace-docs/exports"
  assert_contains "names the missing default" "FROM doesn't exist in the sandbox"
  mk copy-out N=1 FROM=/etc/passwd
  assert_fails "an absolute FROM"
  assert_contains "relative only" "FROM must be a path inside the sandbox"
  mk copy-out N=1 FROM=../1
  assert_fails "a FROM with .."
  assert_contains "no '..'" "FROM must be a path inside the sandbox"
  mk copy-out N=1 FROM=docs/no-such-file
  assert_fails "a FROM that isn't there"
  assert_contains "names it" "FROM doesn't exist in the sandbox"
  mk copy-out N=1 FROM=api/.git
  assert_fails "a clone's .git as FROM"
  assert_contains "says why" "FROM is a .git folder"
  mk copy-out N=1 FROM=api/.git/objects
  assert_fails "inside a clone's .git"
  assert_contains "says why" "FROM is inside a .git folder"
  mkdir -p "$TOOL/1/workspace-docs/exports"
  assert_eq "tree unchanged" "$(tree_state)" "$before"
}

# Another running VM that can write the sandbox's folder stops a copy, as it
# stops a destroy.
test_copy_refuses_when_a_vm_can_write_the_sandbox() {
  mk new
  local before
  before="$(tree_state)"
  fake_vm other running shell "$TOOL/1"
  mk copy-out N=1 FROM=README.md YES=1
  assert_fails "make copy-out"
  assert_contains "names the other VM" "can write its folder"
  assert_contains "says how to fix it" "sbx stop"
  assert_eq "tree unchanged" "$(tree_state)" "$before"
}

# .copies must be a real folder outside every sandbox folder: a symlink
# pointing into a sandbox isn't.
test_copy_refuses_a_symlinked_copies_folder() {
  mk new
  ln -s "$TOOL/1" "$TOOL/.copies"
  local before
  before="$(tree_state)"
  mk copy-out N=1 FROM=README.md YES=1
  assert_fails "make copy-out"
  assert_contains "says it's a symlink" "is a symlink"
  assert_eq "tree unchanged" "$(tree_state)" "$before"
}

# The size question comes before the VM is stopped; with a big FROM and no
# terminal, it must say so and stop, not hang.
test_copy_big_without_a_terminal_says_so_and_stops() {
  mk new
  local i
  # A terminal attached would make copy-out.sh ask in it; the test can't answer.
  [[ -t 0 ]] && { : < /dev/tty; } 2>/dev/null && return 0
  mkdir -p "$TOOL/1/big"
  for i in {1..5001}; do : > "$TOOL/1/big/f$i"; done
  local before
  before="$(tree_state)"
  mk copy-out N=1 FROM=big YES=1
  assert_fails "make copy-out with no terminal to ask in"
  assert_contains "shows the totals" "5001 files"
  assert_contains "says why" "no terminal to confirm in -- run it in one, or add BIG=1"
  assert_eq "tree unchanged" "$(tree_state)" "$before"
}

test_copy_byte_total_sums_all_wc_runs() {
  mk new
  # A terminal attached would make copy-out.sh ask in it; the test can't answer.
  [[ -t 0 ]] && { : < /dev/tty; } 2>/dev/null && return 0
  local i name
  name="$(printf 'a%.0s' {1..200})"   # long names force find into several wc runs
  mkdir -p "$TOOL/1/many"
  for i in {1..20000}; do printf x > "$TOOL/1/many/${name}$i"; done
  mk copy-out N=1 FROM=many YES=1
  assert_fails "the 5000-file gate trips, with no terminal to ask in"
  assert_contains "the byte total is the sum over all files, not the last wc run" "20000 files, 19.5K in total"
}

test_copy_in_refuses_bad_from_and_to() {
  mk new
  mk copy-in N=1 YES=1
  assert_fails "missing FROM"
  mk copy-in N=1 FROM=/no/such/host/file YES=1
  assert_fails "missing host FROM"
  echo x > "$TOOL/1/hello.txt"
  mk copy-in N=1 FROM="$TOOL/1/hello.txt" YES=1
  assert_fails "FROM inside a sandbox"
  mkdir -p "$TOOL/.copies/1"
  echo x > "$TOOL/.copies/1/inside.txt"
  mk copy-in N=1 FROM="$TOOL/.copies/1/inside.txt" YES=1
  assert_fails "FROM under .copies"
  mk copy-in N=1 FROM="$TOOL/.copies" YES=1
  assert_fails "FROM naming .copies itself"
  echo x > "$T/host-file.txt"
  mk copy-in N=1 FROM="$T/host-file.txt" TO=../escape YES=1
  assert_fails "TO with .."
  mk copy-in N=1 FROM="$T/host-file.txt" TO=/absolute YES=1
  assert_fails "absolute TO"
  mk copy-in N=1 FROM="$T/host-file.txt" TO=. YES=1
  assert_fails "TO=."
  mk copy-in N=1 FROM="$T/host-file.txt" TO=.git YES=1
  assert_fails "TO=.git"
  ln -s "$T/host-file.txt" "$T/link.txt"
  mk copy-in N=1 FROM="$T/link.txt" YES=1
  assert_fails "symlink FROM"
  mk copy-in N=1 FROM=/ YES=1
  assert_fails "FROM=/"
}

test_copy_in_refuses_to_existing_as_file_or_symlink() {
  mk new
  echo x > "$T/host-file.txt"
  echo blocker > "$TOOL/1/blocker"
  mk copy-in N=1 FROM="$T/host-file.txt" TO=blocker YES=1
  assert_fails "TO is an existing file"
  ln -s "$TOOL/1/workspace-docs" "$TOOL/1/linkdir"
  mk copy-in N=1 FROM="$T/host-file.txt" TO=linkdir YES=1
  assert_fails "TO crosses a symlink"
}
