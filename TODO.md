# TODO

Planned work for sbx-capsule, most important first within each section.

- One item per change, as a checkbox with a short imperative title. Under it:
  why it matters, and what "done" looks like.
- When an item ships, delete it here and add a line to
  [CHANGELOG.md](CHANGELOG.md). Done items don't stay in this file.
- Bugs and security issues go in the issue tracker (security ones privately,
  see [SECURITY.md](SECURITY.md)), not here.

## Next

- [ ] **Shorten generated Agent documents and code comments/documentation**
  - Why: Locally-hosted agents may have limited context allowances. Reducing 
    prompt and file size is beneficial in protecting context and increasing throughput.
  - Verbosity of generated Agents.md/documentation/comments is meaningfully reduced.

- [ ] **Confirm `make run` and `make code` with sbx on macOS**
  - Why: there's been no Mac with sbx to try them on. The read-only
    `.vscode` mount inside a writable workspace was only checked with sbx
    on Linux (WSL2), and `remote.SSH.useLocalServer` is Docker's advice,
    not something seen here.
  - Done when: on a Mac with sbx, `make run` starts a VM, writes to
    `.vscode` from inside it fail, and `make code` connects; the README's
    "haven't been tested" line is removed.

- [ ] **Decide whether `make code` should open an existing VM whose saved agent is invalid**
  - Why: `code.sh` calls `choose_agent` every time, so `make code` on a
    sandbox with a VM now refuses when its saved agent no longer resolves
    (a profile in `.state/<n>/agent` whose file was deleted, say). Before
    profiles, `make code` opened such a VM: an existing VM doesn't need the
    agent resolved. `make run` refuses in the same case, so this may be
    wanted.
  - Done when: either `code.sh` keeps `choose_agent`'s problems only when
    it will create a VM (`rc == 1`) or `AGENT=` was given, with a test that
    `make code` opens the VM with a bad saved agent; or the refusal is
    kept on purpose and the `code.sh` header says so.

- [ ] **Save `AGENT=` from `make code` on an existing VM, as `make run` does**
  - Why: `make run N=<n> AGENT=<x>` on a VM already running `<x>` saves
    `<x>` as the sandbox's own agent when it has none
    (`run.sh`: `[[ -n "${CLI_AGENT:-}" && -z "$SANDBOX_AGENT" ]] && save_agent`).
    `make code` saves it only when it creates the VM, so the two commands
    leave different state for the same request.
  - Done when: `code.sh` saves it in that case too, the README's "One
    sandbox, its own agent" bullet still holds for both, and a test covers
    `make code N=<n> AGENT=<x>` on an existing `<x>` VM writing
    `.state/<n>/agent`.

- [ ] **Mention `AGENT=` in the Makefile's `code` help**
  - Why: `make code` accepts `AGENT=<name>`, but its `##` help text shows
    only `make code N=<n>` (`run`'s shows `[AGENT=profile]`).
  - Done when: the `code` target's help reads like
    `(make code N=<n> [AGENT=profile])`.

- [ ] **Mention the `export` command in the generated AGENTS.md file**
  - Why: `copy` was added, but not `export`.
  - Done when: The generated AGENTS.md file has either:
    - Both `copy` and `export` listed, with warnings for `export` listed as well.
    - Neither command is listed.

## Later

- [ ] **Warn and continue when a clone's branch points at a non-commit in `make export` (and `make push`)**
  - Why: `fetch_out_of_clone` succeeds when a branch points at a non-commit
    object (upload-pack serves the ref fine), so the unguarded
    `rev-parse --verify 'refs/...^{commit}'` in `export.sh` (and the same
    pre-existing pattern in `push.sh`) fails under `set -e` and aborts the
    whole loop: every remaining repo is skipped, and the user sees git's raw
    "expected commit type" error instead of the loop's per-repo
    warn-and-continue. An agent can create such a ref with `git update-ref
    refs/heads/<branch> <non-commit-sha>`.
  - Done when: in both commands, a branch that doesn't dereference to a
    commit is reported with the loop's per-repo warning and the loop
    continues (nothing fetched, written or recorded for that repo), with a
    test for each command.

- [ ] **Warn on uncommitted work in `make export` (opt-in `CHECK=1`)**
  - Why: export moves commits only, and the agent doesn't commit by
    default, so an export that exports little can leave work behind in the
    clone. The "nothing to export" note and the summary reminder cover the
    common case; knowing for sure that a clone has uncommitted changes
    needs `git status` through `sandbox_git`, which needs the VM stopped
    (as in `make destroy`).
  - Done when: `make export N=<n> CHECK=1` stops the VM, checks each
    named clone with `sandbox_git` (hooks off, `core.fsmonitor` off),
    reports uncommitted changes per clone before the confirmation, and a
    test covers both a clean and a dirty clone.

## Research

- [ ] **Support agents beyond sbx's built-in list (e.g. Pi)**
  - Why: Pi isn't one of sbx's built-in agents, but it's a good choice for
    local hosting.
  - Done when: it's clear whether sbx kits can run arbitrary agents. If
    they can, plan general support; if not, write down why.
  - Progress: they can. Pi runs as `dhi.io/pi:latest` with the example
    mixin in `user-config.example/` (local models), and profiles plus
    `AGENT=` cover choosing it per sandbox. Left: confirm cloud providers
    work through `sbx secret` for arbitrary hosts, check `CREDENTIALS`
    against `sbx secret ls`, and record what `sbx ls` reports for a kit VM
    in docs/DOCKER_SANDBOXES.md.

- [ ] **Explore sbx templates**
  - Why: `sbx template save` snapshots a VM. A prepared template could cut
    first-run setup (image pulls, sign-in, dependency installs).
  - Done when: there's a recommendation on whether the tool should create
    or use templates, and how they'd fit with `SBX_CREATE_FLAGS` (`-t`).

## Known gaps

- [ ] **Test the macOS paths**
  - Why: the bash 4 and BSD tool paths haven't been run on a Mac. The
    tests cover `move_into_sandbox`'s non-GNU `mv` path only through a
    stand-in for BSD mv on Linux.
  - Done when: `make test` passes on `macos-latest` in CI
    (`.github/workflows/test.yml`), and any failures it shows are fixed. It
    covers `make new/add/destroy/list/stop` and the injection checks with
    a fake sbx; real sbx on a Mac is the separate "Confirm `make run` and
    `make code`" item. The README's "macOS hasn't been tested yet" line
    then narrows to that item.
