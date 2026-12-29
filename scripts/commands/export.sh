#!/usr/bin/env bash
# Export a sandbox clone's commits to a local branch in the repo's source
# checkout, without pushing to origin and without ever running git with the
# clone as its repository: the clone's .git/config and hooks are the
# agent's, and plain git there would run them as you.
#
# Usage: scripts/commands/export.sh <sandbox number> "<repo> ..."
#        (or: make export N=3 REPO="api web" AS=<branch> [YES=1])
#   AS=<branch>  the local branch in the source checkout to create or
#                fast-forward, from the clone's branch. Required; it never
#                defaults to sandbox/<n>/<repo>, and it may never be a
#                sandbox/* name, a repo's source branch, or a branch that's
#                checked out in a source checkout.
#   YES=1        don't ask before exporting (needed without a terminal).
#
# The branch read from the clone is the sandbox's PUSH_AS if it has one,
# otherwise sandbox/<n>/<repo> -- the same rule make push uses, from the
# sandbox's host-side record, never from the sandbox.
#
# How, per repo:
#   1. Hop 1: a bare repo in a .staging.* folder outside the sandbox,
#      borrowing the source checkout's objects read-only
#      (objects/info/alternates). `git fetch <clone> <branch>` into it
#      (fetch_out_of_clone): only upload-pack runs in the clone, the file
#      transport only, and every received object is checked
#      (transfer.fsckObjects). The source branch's tip is resolved from
#      the source checkout, where plain git is allowed.
#   2. The commits going in -- beyond the source branch's tip, from the
#      staging repo (your config only) -- and a confirmation. A branch that
#      would be overwritten (AS exists but isn't an ancestor) is refused:
#      never a force fetch.
#   3. Hop 2, after the confirmation: `git fetch <staging>
#      refs/sandbox/export:refs/heads/<AS>` run in the source checkout,
#      with no + on the refspec, so a non-fast-forward is refused by git
#      itself. Hooks, FETCH_HEAD and auto-gc are off.
#   4. Record the exported commit in .state/<sandbox>/exported, outside
#      the sandbox, so make destroy counts it as saved.
#
# Only commits move. A repo with no commits beyond the source branch gets
# its "nothing to export" note, which names AGENT_INSTRUCTIONS and make
# copy. The summary always ends with the reminder that uncommitted
# changes in the clone stay in the clone.
#
# Everything is checked first, and every problem listed, before anything
# is fetched or written.
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/../lib/all.sh"

n="${1:-}" specs="${2:-}"
[[ -n "$n" && -n "$specs" ]] || die "usage: make export N=<sandbox number> REPO=\"<repo> ...\" AS=<branch> [YES=1]"
validate_config
warn_old_git
sandbox_dir="$(find_sandbox_dir "$n")"

PROBLEMS=()
# The branch to read from the clone must never be the agent's choice:
# PUSH_AS comes from the sandbox's host-side record.
read_push_as "$sandbox_dir" \
  || die "sandbox $n has no record of its PUSH_AS ($(state_dir_of "$sandbox_dir")/push_as), so it wasn't made by make new here"
AS="${AS:-}"
if [[ -z "$AS" ]]; then
  PROBLEMS+=("AS: name the local branch in the source checkouts to create or fast-forward: make export N=$n REPO=\"...\" AS=<branch>")
elif ! git check-ref-format --branch "$AS" >/dev/null 2>&1; then
  PROBLEMS+=("'$(safe_text "$AS")' isn't a valid branch name")
elif [[ "$AS" == sandbox/* ]]; then
  PROBLEMS+=("AS: sandbox/* names belong to the sandbox clones -- name a branch of your own")
fi

repos=()
for repo in $specs; do
  if [[ -z "${REPOS[$repo]:-}" ]]; then
    PROBLEMS+=("REPO: unknown repo '$(safe_text "$repo")' -- not in your .env (defined: $(known_repos))"); continue
  fi
  clone="$sandbox_dir/$repo"
  if [[ -L "$clone" || ! -d "$clone" ]] || ! is_clone "$clone"; then
    PROBLEMS+=("REPO: $repo isn't a clone in sandbox $n ($clone)"); continue
  fi
  if [[ ! -d "${REPOS[$repo]}/.git" ]]; then
    PROBLEMS+=("$repo: its source checkout (${REPOS[$repo]}) isn't a git repo"); continue
  fi
  if [[ -n "$AS" && "$AS" == "${SOURCE_BRANCHES[$repo]:-}" ]]; then
    PROBLEMS+=("$repo: $AS is its source branch in .env -- make export never writes there. Name a feature branch")
    continue
  fi
  # AS must not be checked out in the source checkout or any of its
  # worktrees: the fetch would leave a working tree out of step with its
  # branch (git refuses the fetch too, but only once it has started).
  if [[ -n "$AS" ]]; then
    while IFS= read -r line; do
      if [[ "$line" == "branch refs/heads/$AS" ]]; then
        PROBLEMS+=("$repo: $AS is checked out in its source checkout or one of its worktrees -- check it out elsewhere first")
        break
      fi
    done < <(git -C "${REPOS[$repo]}" worktree list --porcelain)
  fi
  repos+=("$repo")
done

# The one write into a source checkout must not touch its FETCH_HEAD, which
# takes a git that understands `fetch --no-write-fetch-head`. Probed in the
# first source checkout, where plain git is allowed (never in the clone).
if (( ${#repos[@]} > 0 )) && ! git_supports_export "${REPOS[${repos[0]}]}"; then
  v="$(git_version)"
  PROBLEMS+=("git$( [[ -n "$v" ]] && echo " $v" ) doesn't understand 'git fetch --no-write-fetch-head' -- make export needs it to keep its fetch from writing FETCH_HEAD in the source checkouts")
fi
report_problems "can't export from sandbox $n:"

staging="$(new_staging_dir "$SANDBOX_ROOT")"
trap 'rm -rf -- "$staging"' EXIT

# git on the bare repo: yours and the tool's config only; the pager off.
# shellcheck disable=SC2209  # GIT_PAGER=cat is an env prefix for git, not an assignment
bare_git() { GIT_PAGER=cat git -C "$staging/export.git" "$@"; }

for repo in "${repos[@]}"; do
  src="${REPOS[$repo]}" clone="$sandbox_dir/$repo"
  source_branch="${SOURCE_BRANCHES[$repo]}"
  branch="${SANDBOX_PUSH_AS:-sandbox/$n/$repo}"
  echo
  echo "${C_BOLD}$repo${C_RESET}: $branch -> ${C_BOLD}$AS${C_RESET} in $src"

  rm -rf -- "$staging/export.git"
  init_staging_repo "$staging/export.git" "$src"

  # Hop 1: fetch_out_of_clone (clone.sh) -- pre-check, the file transport
  # only, a time limit, and fsck of what comes in, never running git with
  # the clone as its repository.
  if ! fetch_out_of_clone "$staging/export.git" "$clone" "$branch" \
         "refs/sandbox/export" "$staging/fetch.err"; then
    warn "couldn't read $branch from $repo's clone: $(safe_text "$(head -1 "$staging/fetch.err")")"
    continue
  fi
  sha="$(bare_git rev-parse --verify 'refs/sandbox/export^{commit}')"

  # The source branch's tip, from the source checkout, where plain git is
  # already allowed: its local branch, or what its origin last showed.
  if source_tip="$(git -C "$src" rev-parse --verify "refs/heads/$source_branch^{commit}" 2>/dev/null)"; then
    :
  elif ! source_tip="$(git -C "$src" rev-parse --verify "refs/remotes/origin/$source_branch^{commit}" 2>/dev/null)"; then
    warn "can't resolve $source_branch in $src (no local branch, no origin/$source_branch) -- skipped"
    continue
  fi

  ahead="$(bare_git rev-list --count "$sha" --not "$source_tip")"
  if [[ "$ahead" == 0 ]]; then
    echo "$repo: no commits on $branch beyond $source_branch -- nothing to export. The agent may have left its work uncommitted: ask it to commit (or set AGENT_INSTRUCTIONS in .env), or commit it yourself in make code N=$n. make copy-out takes uncommitted files."
    continue
  fi

  # Where AS is now, in the source checkout, if at all.
  as_sha="$(git -C "$src" rev-parse --verify "refs/heads/$AS^{commit}" 2>/dev/null || true)"
  if [[ "$as_sha" == "$sha" ]]; then
    echo "  $AS is already at ${sha:0:12} -- already exported"
    record_export "$sandbox_dir" "$repo" "$sha" "$AS"
    continue
  fi
  if [[ -n "$as_sha" ]]; then
    if ! bare_git merge-base --is-ancestor "$as_sha" "$sha"; then
      warn "$AS in $src has commits the clone doesn't (${as_sha:0:12}); overwriting it is never allowed -- pick another AS or rebase inside the VM. Not exported."
      continue
    fi
    range=("$sha" --not "$as_sha")
    what="fast-forwards"
  else
    range=("$sha" --not "$source_tip")
    what="creates"
  fi
  count="$(bare_git rev-list --count "${range[@]}")"
  echo "  $what $AS, $count commit(s):"
  # Commit messages are the agent's: printed through safe_text.
  while IFS= read -r line; do
    echo "    $(safe_text "$line")"
  done < <(bare_git log --format='%h %an: %s' --max-count=30 "${range[@]}")
  (( count <= 30 )) || echo "    ... and $(( count - 30 )) more"

  if [[ -z "${YES:-}" ]]; then
    if [[ ! -t 0 ]] && ! { : < /dev/tty; } 2>/dev/null; then
      die "no terminal to confirm in -- run it in one, or add YES=1"
    fi
    read -r -p "  Export? [y/N] " answer < /dev/tty || answer=""
    if [[ "${answer,,}" != y && "${answer,,}" != yes ]]; then
      echo "  skipped"
      continue
    fi
  fi

  # Hop 2: the one write into the source checkout, and only now. Plain git
  # is allowed there (it's your repo); hooks, FETCH_HEAD and auto-gc are
  # switched off (--no-write-fetch-head was probed for above), and the
  # refspec has no +, so git itself refuses a non-fast-forward.
  # shellcheck disable=SC2209  # GIT_ALLOW_PROTOCOL=file is an env prefix for git, not an assignment
  if ! GIT_ALLOW_PROTOCOL=file git -C "$src" \
       -c core.hooksPath=/dev/null -c transfer.fsckObjects=true \
       -c gc.auto=0 -c maintenance.auto=false \
       fetch --quiet --no-tags --no-recurse-submodules --no-write-fetch-head \
       "$staging/export.git" "refs/sandbox/export:refs/heads/$AS"; then
    warn "export of $repo failed (above) -- nothing recorded"
    continue
  fi
  record_export "$sandbox_dir" "$repo" "$sha" "$AS"
  echo "  ${C_GREEN}exported${C_RESET} ${sha:0:12} to $AS in $src"
done

echo
echo "Only commits were exported; uncommitted changes in the clone stay there."
