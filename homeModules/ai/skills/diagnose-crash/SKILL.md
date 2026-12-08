---
name: diagnose-crash
description: >
  Diagnose and fix why a program crashed on this machine, from a systemd-coredump
  core dump. Use when a process has segfaulted, aborted, or otherwise dumped core,
  or when asked why an application crashed. Triggers: crash, segfault, SIGSEGV,
  SIGABRT, core dump, coredumpctl, backtrace symbolization.
---

# Diagnosing and Fixing a Crash

Work from evidence. The goal is an honest account of what happened, not a
plausible-sounding story, followed by a fix: first on this machine, then in the
dotfiles config if the root cause lives there.

This machine runs NixOS and is configured by the dotfiles repo (NixOS modules,
home-manager modules, Clan inventory). Read its `AGENTS.md` and find the modules
that configure the crashed program for this host before deciding on a fix.

## 1. Diagnose

### Establish the facts

Start with `coredumpctl info <pid>`. Note the command line, which often reveals
what the program was doing when it died. Use `coredumpctl list` to determine
whether this is a one-off or a recurring crash. Read the journal of the unit
that owns the process in the minutes before the crash.

### Rule out resource exhaustion

Check `free -h` and the journal around the crash for OOM kills. An OOM kill is
not a bug in the killed process.

### Correlate the timeline

Compare the crash timestamp against the journal, recent deployments
(`ls -l /nix/var/nix/profiles/` and the home-manager generations), and recent
commits in the dotfiles repo. A crash beginning immediately after an update
points at that update.

### Read the whole core

Inspect all thread stacks, not only frame 0. Other threads can show in-flight
thumbnailers, image loaders, IPC readers, or GPU work. Flag third-party code in
the address space, but do not assign blame without evidence.

### Symbolize when possible

`gdb` is usually not on PATH; run it with `nix shell nixpkgs#gdb`. Use a private
temporary file and always remove it when finished:

```bash
core=$(mktemp -t crash-XXXXXX.core)
trap 'rm -f "$core"' EXIT
coredumpctl dump <pid> --output="$core"
nix shell nixpkgs#gdb -c gdb -q <executable> "$core" \
  -batch -ex 'thread apply all bt'
```

Binaries in `/nix/store` are normally stripped and have no separate debug
output, so expect `??` frames. Library names (`libpipewire-module-x11-bell.so`)
and exported symbols still narrow it down. Distribution debuginfod servers such
as `debuginfod.archlinux.org` do not index Nix store builds; skip them. Only
packages built with `separateDebugInfo` have a `debug` output, and gdb finds it
only when the host enables `environment.enableDebugInfo` or
`services.nixseparatedebuginfod`.

A core dump is a copy of process memory and may contain passwords, tokens, and
private documents. Never leave an extracted core in `/tmp`. Do not invent
function names when debug symbols are unavailable.

## 2. Restore service on this machine

Get the affected program running again with the smallest change that works, for
example:

- Restart the failed unit (`systemctl --user restart <unit>` or
  `systemctl restart <unit>`), and start companions that did not come back
  (socket-activated units such as `pipewire-pulse` often stay stopped).
- Add a temporary user-level config drop-in (`~/.config/<program>/...`) that
  disables the crashing feature.

Verify the program works (unit active, the feature responds, no new crash in
the journal). Record every change exactly, with how to undo it. Do not edit
`/etc` or the Nix store, and do not run `nixos-rebuild`, `nh os switch`, or
`clan machines update`.

## 3. Fix the root cause in the dotfiles

If the cause belongs in the configuration (an option, a module, a package
override), fix it in the dotfiles worktree on a `fix/...` branch:

1. Make the change in the relevant module, following `AGENTS.md`.
2. Run `nix fmt`.
3. Build the affected host:
   `nix build .#nixosConfigurations.<host>.config.system.build.toplevel`.
4. Commit as `fix(<scope>): ...` and open a PR against `main`. Do not enable
   auto-merge and do not deploy.

If the bug is upstream and no config change avoids it, say so and skip the PR.

## Report

1. What crashed and what it was doing.
2. The likely mechanism, separating proven facts from inference.
3. Whether user data was lost and where it can be recovered.
4. What you changed on this machine to restore service, and how to undo each
   change once the config fix is deployed.
5. The PR URL, or why no config change was needed.

Be clear when the evidence is ambiguous.
