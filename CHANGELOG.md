# Changelog

All notable changes to sbx-capsule are recorded here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and the project uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
Every change to the `.env` format or the make targets is listed here, with
how to migrate.

## [Unreleased]

### Changed (breaking)

- `make copy` is renamed to `make copy-out` (no alias kept); `make copy-out`
  with `FROM` omitted now defaults to `workspace-docs/export`, and an empty
  indicated directory fails with a warning before any VM is stopped.
  `make new` now creates `workspace-docs/{import,export}` in every sandbox.
  The generated `AGENTS.md` instructs the agent to put files needing to be
  taken out in `workspace-docs/export/` and to check `workspace-docs/import/`
  before the rest of the workspace.

### Added

- `make ssh N=<n>`: SSHes into a sandbox's VM in this terminal (an interactive shell in the VM's workspace), creating the VM first if there isn't one and starting a stopped one. Needs only `sbx setup ssh`; `AGENT=<name>` on a fresh sandbox saves that as its own agent, as for `make code`. Refuses without a terminal.

- `make copy-in N=<n> FROM=<host path> [TO=workspace-docs/import] [BIG=1] [YES=1]`: copies a host file or folder into a sandbox, landing in `$TO/<YYYYmmdd-HHMMSS>/<basename of FROM>` (never overwriting), stopping the VM first and re-checking it stayed stopped.

- `make export N=<n> REPO="<repo> ..." AS=<branch> [YES=1]`: takes a
  clone's commits into a local branch in its source checkout, without
  pushing to origin and without ever running git with the clone as its
  repository (its config and hooks are the agent's). Reads the sandbox's
  `PUSH_AS` branch (else `sandbox/<n>/<repo>`) out of the clone over a
  staging fetch (`upload-pack`, the file transport only, fsck on), shows
  the commits, asks, then creates or fast-forwards `AS` in the source
  checkout with one `git fetch` (hooks off, no `FETCH_HEAD`, no force). `AS`
  is required, and `sandbox/*` names, a repo's source branch, and a branch
  checked out in a source checkout or one of its worktrees are refused. A
  repo with no commits beyond its source branch gets a note, not a question
  (it names `AGENT_INSTRUCTIONS` and `make copy-out`), and the summary always
  ends with the reminder that uncommitted changes stay in the clone. `make
  destroy` counts exported commits as saved (`.state/<n>/exported`, next to
  `make push`'s record). Needs a git that accepts
  `git fetch --no-write-fetch-head` (probed for, not version-pinned);
  `make doctor` notes a git without it.
- `make copy-out N=<n> [FROM=<path>] [BIG=1] [YES=1]` (FROM defaults to `workspace-docs/export`): copies a file or folder
  out of a sandbox into the tool's gitignored
  `.copies/<n>/<YYYYmmdd-HHMMSS>/`, without the VM ever seeing the
  destination. `FROM` is
  relative to the sandbox's root (no `..`, no symlink component, never a
  `.git` or a path inside one). If the copy is big (over 5,000 files or
  500 MB) it asks before stopping the VM; `BIG=1` skips that question,
  `YES=1` skips only the "this stops the sandbox's VM" confirmation (a
  running VM is stopped like `make destroy`; any other running VM that can
  write the sandbox is refused first). The copy is built in a
  `.staging.*` folder the VM can't see -- links are never followed, and
  `.git` folders, symlinks, FIFOs, sockets and devices are skipped and
  listed -- and it is only kept while the sandbox stays quiesced: if the
  VM is running again by the time the walk finishes, nothing is kept. The
  summary says where the copy landed, what was skipped, and that files in
  the sandbox are untrusted (inspect before running anything) and that a
  copy doesn't save the sandbox's work (uncommitted changes still block
  `make destroy` without `FORCE=1`).
- Agent profiles: `user-config/agents/<name>.env` names an agent (built-in
  or a kit reference such as `dhi.io/pi:latest`) with its `ARGS`, extra
  `sbx run` flags for creating its VM (`CREATE_FLAGS`, e.g. `--kit`) and the
  sbx secrets it uses (`CREDENTIALS`, names only). `AGENT` in `.env` may name
  one. Only those four settings are allowed; `-e`/`--env`/`--env-file` are
  refused in a profile, since the agent can read what they pass. `make
  doctor` checks every profile.
- A sandbox's own agent: `make new AGENT=<name>`, `make run N=<n>
  AGENT=<name>` or `make code N=<n> AGENT=<name>` saves it outside the
  sandbox (`.state/<n>/agent`), so later changes to `.env`'s `AGENT` don't
  affect it. Switching a sandbox whose VM runs another agent needs
  `FRESH=1`. Only a command-line `AGENT=` counts. `make list` shows each
  sandbox's own agent, and `make run` notes when a profile changed since
  its VM was made.
- `user-config/` (gitignored): your own profiles, local kits and kit args
  files for this checkout, outside every VM. The tracked `user-config.example/`
  is its template (copy it with `cp -R user-config.example user-config`;
  `make init` does not): it sets up Pi on a model server on your machine (a
  kit mixin for `dhi.io/pi:latest`, checked by hand with sbx). The same kit
  installs the pi-subagents extension at VM creation, which is why it allows
  `registry.npmjs.org` -- in the network policy's install phase only, closed
  before the agent starts. The merged kit hasn't been rechecked on a fresh VM.
- A default `AGENT_INSTRUCTIONS` entry (in `.env.default`) asking agents to
  keep notes, plans and verification docs in `workspace-docs/` at the sandbox
  root; `/workspace-docs/` is gitignored. `.env`'s `AGENT_INSTRUCTIONS` are
  added after the default ones, not instead of them.

- `AGENT_INSTRUCTIONS` in `.env`: a list of plain-text instructions written
  into every new sandbox's `AGENTS.md` under "User instructions", ahead of
  the tool's own rules and marked as taking priority over them. `make new`
  rejects blank entries; `make doctor` shows how many are set.

### Security

- `check_sbx_ssh` (used by `make code`, `make doctor` and `make ssh`) now requires the resolved `ProxyCommand` to be exactly `sbx ssh proxy %n` (trailing whitespace only), so a shell-chained value no longer passes, and refuses `UserKnownHostsFile /dev/null`. If `sbx` ever changes the exact `ProxyCommand` it writes, `make code` / `make ssh` refuse and `make doctor` reports it, rather than trusting an unrecognised form.

### Changed

- Relative paths for `--kit`, `--kit-args-file` and `--env-file` in
  `SBX_CREATE_FLAGS`, and a local kit path in `AGENT`, are now taken from
  the tool's folder, not the directory make was run from. They must exist
  and mustn't be inside a sandbox folder (which its VM can write), through
  symlinks too. **Migration:** move a kit or args file kept in a sandbox
  folder into `user-config/`.
- `AGENT_ARGS` keys may be kit references, not only built-in agents.
- `make run` on an existing VM compares its agent with the sandbox's agent
  only when sbx reports a built-in one, so a VM made from a kit no longer
  gets a spurious "created with" warning.
- `make code N=<n>` creates the sandbox's VM when it has none, instead of
  stopping with "start it once with make run". It makes the same VM `make run`
  would (the sandbox's own agent, else `AGENT`, including a profile's
  `CREATE_FLAGS`, and the same mounts and `SBX_CREATE_FLAGS`) with
  `sbx create`, which doesn't attach the agent, so `make run N=<n>` or a
  terminal in the VM still runs it. Every check runs before anything is
  created. Nothing changes for an existing VM.

- The generated `AGENTS.md` no longer tells the agent to commit: its git
  rule now covers only pushing ("never push", or "you may push your branch"
  with `AGENT_GIT_PUSH=yes`). **Migration:** to keep the agent committing
  its work, add an instruction such as
  `AGENT_INSTRUCTIONS=("Commit your work as you go.")` to `.env`; to have
  it wait for you, say that instead. Existing sandboxes keep their
  `AGENTS.md`.
- The README's Quickstart now goes from nothing to a first sandbox: it
  links Docker's `sbx` install guide, then adds signing in to sbx,
  setting its network policy, turning off its SSH agent forwarding (which
  `make run` otherwise refuses), a minimal `.env` and signing the agent in. docs/DOCKER_SANDBOXES.md also links Docker's guide
  in place of its own `sbx` install commands. A stray heading at the end of
  the README is gone.

### Fixed

- `make test` passes shellcheck: a tracked `.shellcheckrc` lets it follow
  each command's `source` of `scripts/lib/all.sh` and treats the sourced
  helper and test files as bash. The intentional findings left have a
  `# shellcheck disable=` that says why.

## [1.0.0] - 2026-11-09

First public release.

### Added

- `make new WITH="repo repo:branch ..." [TITLE=name] [PUSH_AS=branch]
  [EMPTY=1]` creates a numbered sandbox folder (`<n>/` or `<n>-<TITLE>/`)
  holding a full git clone of each repo, started from fresh `origin` state
  on its `SOURCE_BRANCHES` entry or the branch named after `:`. `PUSH_AS`
  names the branch every repo works on, tracking `origin/<branch>`; it's
  refused if invalid, a source branch, or used by another sandbox. With no
  repos (or `EMPTY=1`) the sandbox starts empty.
- `make run N=<n> [ARGS="..."] [FRESH=1]` starts the configured agent in a
  Docker Sandbox (`sbx`) microVM that mounts only the sandbox folder, or
  reattaches to it. `FRESH=1` recreates the VM from the current `.env`.
- `make code N=<n>` opens a sandbox in VS Code running inside its VM, over
  Remote-SSH, with workspace settings (mounted read-only) that keep your
  credentials and ports out of it.
- `make add N=<n> REPO="repo repo:branch ..."` clones more repos into a
  sandbox and records them in its `README.md`.
- `make fetch N=<n> [REPO="..."]` fetches `origin` from the host and hands
  new commits to the agent as a bundle in the sandbox, so the VM needs no
  network access to your git host.
- `make push N=<n> REPO="repo ..." [AS=branch] [YES=1]` pushes a clone's
  branch from the host without running git in the clone, to the
  sandbox's `PUSH_AS` (or `AS`), never forcing and never to a source
  branch.
- `make destroy N=<n> [FORCE=1]` removes a sandbox's VM, clones and
  generated files, refusing while any repo has uncommitted changes,
  stashes, an operation in progress, or commits on no origin branch, and
  archives leftover notes to `.archive/`.
- `make list`, `make stop N=<n>` / `ALL=1`, `make prune [YES=1]` (remove
  VMs whose sandbox folder is gone), `make init` (create `.env` from
  `.env.example`), `make doctor` (a read-only check of tools, sbx, `.env`,
  repos, host safety and VS Code setup, with a fix for each problem) and
  `make help`.
- Configuration in a personal `.env` (plain bash) over the tracked
  `.env.default`: `REPOS`, `SOURCE_BRANCHES`, `DEFAULT_REPOS`,
  `REPO_GROUP`, `REPO_DESC`, `AGENT` (any sbx built-in agent or a kit
  reference), `AGENT_ARGS`, `SBX_CREATE_FLAGS`, `SBX_NAME_PREFIX`,
  `AGENT_GIT_PUSH`, `SANDBOX_NOTES_FILE`, `VSCODE_CMD`, `VSCODE_PROFILE`
  and `VSCODE_USER_DIR`. Every command validates it first and lists every
  problem at once.
- Each sandbox gets a `README.md` for you, an `AGENTS.md` of rules for the
  agent (with `CLAUDE.md` and `GEMINI.md` shims importing it), and
  `.vscode/settings.json`.
- VM names carry an id derived from the checkout's path, so two checkouts
  of the tool never share a VM, and every command finds a sandbox's VM by
  what it mounts, not by name alone.
- `make test`: a plain-bash test suite run against scratch copies of the
  tool with a fake `sbx`, covering the make targets, failure paths,
  host-side injection payloads and the host safety checks.
- Docs: README, docs/DESIGN.md, docs/DOCKER_SANDBOXES.md, CONTRIBUTING.md,
  SECURITY.md (with a private vulnerability report form) and AGENTS.md for
  agents working on the tool.

### Security

- The sandbox folder is treated as untrusted on the host. No command
  sources or executes a file from it, reads through a symlink or FIFO
  there, or looks through a symlink in place of a clone. Files are read
  from hard-link snapshots outside the sandbox, new clones are built
  outside it and moved in, and names from it are printed with control
  characters replaced.
- Host-side git on a clone switches off everything that could run a
  command (fsmonitor, hooks, filter drivers, signature programs, pagers,
  network transports), refuses a config that isn't a regular file or
  includes other files, and is stopped after 120 seconds. `make destroy`
  stops the sandbox's VM before checking its clones.
- Clones are seeded by fetching the source checkout's `origin/*` branches,
  so no git object files are shared with your checkouts.
- `make push` reads its target from `.state/`, outside the sandbox, and
  fetches the branch out through `upload-pack` instead of running git in
  the clone.
- `make run` and `make code` refuse while any sbx VM can write this
  checkout (outside its sandbox folders) or a source checkout, at its own
  path or another, while sbx forwards your SSH agent with
  `AGENT_GIT_PUSH=no`, or while sbx would mount your agent's skills store
  writable. They fail closed when sbx doesn't answer.
- `SBX_CREATE_FLAGS` takes flags only: the flags the tool manages,
  `--mount`, `--skills readwrite` and bare folders are refused.
- Make variables reach the scripts through the environment, never as shell
  code.
- `make doctor` audits each clone for config and hooks that would run on
  the host, and notes a git below the upstream fixes for CVE-2022-23521
  and CVE-2024-32465; `make push`, `make fetch` and `make destroy` warn
  for a git series that never got them.

### Requirements

- bash 4+, git 2.23+ and make; Docker Sandboxes (`sbx`, checked against
  v0.50.1 and v0.51.0) for `make run` and `make code`; jq is optional.
- macOS, Windows 11 (inside WSL2) or Ubuntu 24.04+. macOS hadn't been
  tested at release: see the README's requirements.

Version links go here once the public repository and its tags exist:
[Unreleased]: https://github.com/proangelos/sbx-capsule/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/proangelos/sbx-capsule/releases/tag/v1.0.0
