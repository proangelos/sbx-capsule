# user-config

Your own files for this checkout of sbx-capsule: agent profiles, local kits
and kit args files. `user-config/` is gitignored, like `.env`. This folder,
`user-config.example/`, is the tracked template. `make init` doesn't copy it; when you want it, run
`cp -R user-config.example user-config` (from the tool's folder, and only if
`user-config/` doesn't exist yet).

No sandbox VM mounts `user-config/`, so no agent can change what the next VM
is created with. Keep it that way: the tool refuses profiles, kits and args
files that are inside a sandbox folder.

```
user-config/
  agents/<name>.env           agent profiles: make new AGENT=<name>, make run N=<n> AGENT=<name>
  kits/<kit>/<kit>.yaml       local sbx kits (mixins) that profiles add with --kit
  <kit>.args                  kit args files (--kit-args-file): <kit>.<arg>=<value> lines
```

The examples set up Pi on models served by your own machine:

1. `agents/pi.env.example`: rename it to `agents/pi.env`.
2. `pi-local-models.args.example`: rename it to `pi-local-models.args`, and
   put in your model ids (`curl -s http://127.0.0.1:8080/v1/models` on the
   host lists them). No quotes around `default_model`.
3. `kits/pi-local-models/`: change the port there if your server isn't on
   8080.
4. `make doctor` checks the profile. Then `make new AGENT=pi` and
   `make run N=<n>`.

The kit also installs the [pi-subagents](https://pi.dev/packages/pi-subagents)
extension when the VM is created. **That is why the kit allows
`registry.npmjs.org`**: only during the network policy's install phase, which
is closed before the agent starts, so the running agent has no npm access.
The version is pinned (0.88.0), in the install hook and in the `packages`
arg's default; keep them in step when you bump it, and read a Pi package's
source first, since packages run code. To go without the extension, see the
kit's comments. The subagents install hasn't been rechecked on a fresh VM
since the kits were merged.

Never put API keys in these files: name them in a profile's `CREDENTIALS`
and set them with `sbx secret set` (README.md, "Kit-based agents and
profiles").
