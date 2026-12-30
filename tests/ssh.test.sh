# make ssh: the fake sbx (tests/fake-sbx/sbx) and fake ssh
# (tests/fake-ssh/ssh), under a pseudo-terminal (mk_tty in tests/lib.sh),
# since make ssh refuses without one.

ssh_calls() { cat "$FAKE_SSH_DIR/calls" 2>/dev/null || true; }
sbx_calls() { cat "$FAKE_SBX_DIR/calls" 2>/dev/null || true; }

test_ssh_existing_vm_ssh_no_create() {
  mk new
  fake_vm "$(vm_name "$TOOL/1")" running claude "$TOOL/1" "$TOOL/1/.vscode:ro"
  mk_tty ssh N=1
  assert_ok "make ssh on an existing VM"
  assert_eq "ssh runs with -- and the VM's host" "$(ssh_calls)" "-- $(vm_name "$TOOL/1").sbx"
  [[ "$(sbx_calls)" != *"create --name"* ]] || _fail "no sbx create was sent (calls: $(sbx_calls))"
  [[ "$(sbx_calls)" != *" run --name"* ]] || _fail "no sbx run was sent (calls: $(sbx_calls))"
}

test_ssh_no_vm_creates_then_ssh() {
  mk new
  mk_tty ssh N=1
  assert_ok "make ssh creates the VM, then sshes"
  assert_eq "ssh runs after creation" "$(ssh_calls)" "-- $(vm_name "$TOOL/1").sbx"
  [[ "$(sbx_calls)" == *"create --name $(vm_name "$TOOL/1")"* ]] || _fail "sbx create was sent (calls: $(sbx_calls))"
  # The created VM has the same workspaces as make code's: the folder,
  # then .vscode read-only.
  local vms
  vms="$(cat "$FAKE_SBX_DIR/vms")"
  [[ "$vms" == *"$TOOL/1"$'\t'*"$TOOL/1/.vscode:ro"* ]] || _fail "created VM mounts the folder and .vscode read-only (vms: $vms)"
  assert_exists "the .vscode settings were written" "$TOOL/1/.vscode/settings.json"
}

test_ssh_stopped_vm_ssh_without_start() {
  mk new
  fake_vm "$(vm_name "$TOOL/1")" stopped claude "$TOOL/1" "$TOOL/1/.vscode:ro"
  mk_tty ssh N=1
  assert_ok "make ssh on a stopped VM"
  assert_eq "ssh runs (ssh starts the VM)" "$(ssh_calls)" "-- $(vm_name "$TOOL/1").sbx"
  [[ "$(sbx_calls)" != *"create --name"* ]] || _fail "no sbx create was sent (calls: $(sbx_calls))"
}

test_ssh_agent_on_creation_is_saved() {
  mk new
  mk_tty ssh N=1 AGENT=codex
  assert_ok "make ssh with AGENT= on a fresh sandbox"
  assert_eq "the agent is saved as the sandbox's own" "$(cat "$TOOL/.state/1/agent")" "codex"
  [[ "$(sbx_calls)" == *"create --name $(vm_name "$TOOL/1")"* ]] || _fail "sbx create was sent (calls: $(sbx_calls))"
}

# Each bad `ssh -G` variant must refuse, with its own message, before
# anything is created or ssh is invoked.
test_ssh_bad_ssh_config_refuses() {
  local variant want
  mk new
  for variant in nopc forwardagent ask devnull chained; do
    echo "$variant" > "$FAKE_SSH_DIR/variant"
    case "$variant" in
      nopc|chained) want="doesn't connect through sbx" ;;
      forwardagent) want="forwards your agent" ;;
      ask) want="doesn't check the host key strictly" ;;
      devnull) want="/dev/null" ;;
    esac
    mk_tty ssh N=1
    assert_fails "make ssh with ssh -G variant $variant"
    assert_contains "variant $variant says why" "$want"
    [[ "$(sbx_calls)" != *"create --name"* ]] || _fail "variant $variant: no sbx create was sent (calls: $(sbx_calls))"
    [[ -z "$(ssh_calls)" ]] || _fail "variant $variant: ssh was not invoked (calls: $(ssh_calls))"
    rm -f "$FAKE_SSH_DIR/variant" "$FAKE_SSH_DIR/calls"
  done
}

test_ssh_trailing_space_proxycommand_is_accepted() {
  mk new
  echo trailing > "$FAKE_SSH_DIR/variant"
  fake_vm "$(vm_name "$TOOL/1")" running claude "$TOOL/1" "$TOOL/1/.vscode:ro"
  mk_tty ssh N=1
  assert_ok "a ProxyCommand with trailing whitespace is accepted"
  assert_eq "ssh runs" "$(ssh_calls)" "-- $(vm_name "$TOOL/1").sbx"
}

test_ssh_refuses_when_host_exposure_fails() {
  mk new
  echo true > "$FAKE_SBX_DIR/agentfwd"
  mk_tty ssh N=1
  assert_fails "make ssh with agent forwarding and AGENT_GIT_PUSH=no"
  assert_contains "says why" "ssh.agentForwardingEnabled=true"
  [[ "$(sbx_calls)" != *"create --name"* ]] || _fail "no sbx create was sent (calls: $(sbx_calls))"
  [[ -z "$(ssh_calls)" ]] || _fail "ssh was not invoked (calls: $(ssh_calls))"
}

test_ssh_no_tty_refuses() {
  mk new
  mk ssh N=1
  assert_fails "make ssh without a terminal"
  assert_contains "says why" "needs a terminal"
  [[ "$(sbx_calls)" != *"create --name"* ]] || _fail "no sbx create was sent (calls: $(sbx_calls))"
  [[ -z "$(ssh_calls)" ]] || _fail "ssh was not invoked (calls: $(ssh_calls))"
}

test_ssh_non_numeric_n_refuses() {
  mk new
  mk_tty ssh N=abc
  assert_fails "make ssh with a non-numeric N"
  assert_contains "says why" "sandbox number must be a number"
  # Metacharacters in N refuse too (make's own parsing may take the
  # usage guard instead of the number check), and never run as shell.
  mk_tty ssh 'N=1; touch '"$T/pwned"
  assert_fails "make ssh with a semicolon in N"
  assert_missing "the metacharacters did not run" "$T/pwned"
  # shellcheck disable=SC2016  # the $() is the test input, not shell code
  mk_tty ssh 'N=$(touch '"$T/pwned2"')'
  assert_fails "make ssh with a $() in N"
  assert_missing "the $() did not run" "$T/pwned2"
}

test_ssh_dash_leading_vm_name_uses_dashdash() {
  mk new
  local vm
  vm="-$(vm_name "$TOOL/1")"
  fake_vm "$vm" running claude "$TOOL/1" "$TOOL/1/.vscode:ro"
  mk_tty ssh N=1
  assert_ok "make ssh on a dash-leading VM name"
  assert_eq "ssh is given -- before the host" "$(ssh_calls)" "-- $vm.sbx"
}
