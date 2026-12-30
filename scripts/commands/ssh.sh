#!/usr/bin/env bash
# SSH into a sandbox's sbx VM in this terminal: an interactive shell in
# the VM's workspace, the terminal counterpart of make code. If the
# sandbox has no VM yet, this creates one first, the same VM make code
# would create (the sandbox's own agent, else AGENT in .env, a profile's
# CREATE_FLAGS and .env's SBX_CREATE_FLAGS, the same mounts), but with
# `sbx create`, which doesn't attach the agent. SSHing to a stopped VM
# starts it, so no explicit start step is needed.
#
# Usage: scripts/commands/ssh.sh <sandbox number>    (or: make ssh N=3)
#   AGENT=<spec>                  (CLI_AGENT) the sandbox's own agent, as for
#                                 make run and make code: saved, and used
#                                 for the VM make ssh creates when there
#                                 isn't one. It has no effect on an
#                                 existing VM (a VM keeps the agent it was
#                                 created with).
#
# No remote command is passed: make ssh is only an interactive shell.
# For a command, use raw `ssh <vm>.sbx <cmd>`.
#
# Needs, once: `sbx setup ssh` (README.md, "Reviewing and editing a
# sandbox"). The Windows-ssh.exe block and VS Code settings are
# make-code-only; make ssh uses the terminal's own ssh client. Refuses,
# listing every problem, when:
#   - there is no terminal (stdin and stdout are both a TTY is required;
#     this prevents scripted VM starts, it doesn't prove a human is
#     present);
#   - make run would refuse (check_host_exposure,
#     scripts/lib/host_safety.sh);
#   - <vm>.sbx doesn't connect through sbx with host-key checking on
#     and agent forwarding off (check_sbx_ssh);
#   - no VM exists and the sandbox's .vscode folder can't be used, or
#     the name it would take is held by another VM.
# All of these are checked before anything is created, so a refusal
# creates and starts nothing. It does not check the VM's mounts beyond
# check_host_exposure (see SECURITY.md).
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/../lib/all.sh"

n="${1:-}"
[[ -n "$n" ]] || die "usage: make ssh N=<sandbox number>"
# Refuse without a terminal before any sbx work: a non-TTY call has no
# interactive shell, so it must not create or start a VM.
[[ -t 0 && -t 1 ]] || die "make ssh needs a terminal (stdin and stdout must both be a TTY) -- run it from a terminal, not a script"
sandbox_dir="$(find_sandbox_dir "$n")"
have_sbx || die "sbx (Docker Sandboxes) isn't installed -- see docs/DOCKER_SANDBOXES.md"

# shellcheck disable=SC2034  # PROBLEMS is appended to by the checks below
PROBLEMS=()
check_sandbox_vm "$sandbox_dir" "$n" ssh
check_sbx_ssh ssh
report_problems "can't ssh into sandbox $n:"

if (( SANDBOX_VM_RC == 1 )); then
  create_sandbox_vm "$sandbox_dir" "$n" "(no agent is started)" ssh
fi

# `--` stops a dash-leading VM name being read as an ssh option; ssh
# allocates a TTY itself for an interactive stdin, so no -t is needed.
exec ssh -- "${SANDBOX_VM_NAME}.sbx"
