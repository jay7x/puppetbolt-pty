# `pty` [OpenBolt](https://docs.openvoxproject.org/openbolt/latest/) module

## Table of Contents

1. [Description](#description)
1. [Usage](#usage)
1. [Migrating from 0.5.0](#migrating-from-050)
1. [Reference](#reference)
1. [Development](#development)

## Description

The module provides resources to spawn a command on a PTY and to interact with
it from the Puppet DSL.

## Usage

Use the `pty::spawn()` function in an
[OpenBolt](https://docs.openvoxproject.org/openbolt/latest/) plan to spawn a
command on a newly allocated PTY. In a block form, this function yields a
PTY::IO object as a block parameter. When the function has no block, it'll
return a PTY::IO object. Use the PTY::IO object to interact with the process
spawned.

The command can be given in two forms:

* An array of the program and its arguments, like `['/usr/bin/ssh', $host]`. No
  shell is involved.
* A string, like `'echo a; echo b'`. It's run by `/bin/sh` if it uses shell
  syntax. Don't interpolate untrusted values into it, use the array form.

Environment variables can be set with the `env` option. They're added to the
inherited ones, and an undef value removes a variable. This also keeps a secret
out of the command line, which other users can see:

```puppet
  pty::spawn(['/usr/bin/ssh', $host], { 'env' => { 'TERM' => 'dumb', 'SSH_AUTH_SOCK' => undef } }) |$pty| {
    # ...
  }
```

A console which doesn't use UTF-8 needs the `encoding` option. The plan still
works with UTF-8 strings, the module converts them both ways:

```puppet
  pty::spawn(['/usr/bin/ssh', $host], { 'encoding' => 'ISO-8859-1' }) |$pty| {
    # ...
  }
```

Sending a character the encoding can't represent fails with a
`pty/encoding-error`. Invalid bytes received are replaced by U+FFFD.

### Session options

These `pty::spawn()` options save calling the matching methods. When an option
isn't passed, or is undef, nothing changes.

* `debug`: `true` enables debug messages on stderr, like `set_debug(true)`.
* `raw`: `true` switches the PTY to raw mode, like `set_raw()`. The command is
  already running by then, and may set terminal modes of its own.
* `prompt`: the prompt to expect, like `set_prompt()`. With `default`
  it's detected (but see the WARNING about prompt detection below!)

```puppet
  pty::spawn(['/bin/bash', '--norc', '--noediting'], { 'raw' => true, 'prompt' => default }) |$pty| {
    $pty.run('hostname').strip()
  }
```

### Prompt detection

**WARNING:** Detecting the prompt sends Enter. `set_prompt(default)`
does it right away, and `'prompt' => default` on the first `run()`. Finish
logging in with `expect()` and `send_line()` before that. At a password prompt, Enter
submits an empty password, which may be detected as the prompt and can count
towards account lockout.

Enter is sent until two replies in a row end with the same line, which takes a
couple of seconds. That line is then expected literally at the start of a line.
If no prompt is detected in 10 seconds, it fails with a
`pty/prompt-not-detected` error.

Use an explicit regular expression if the prompt has a changing part, such as a
clock. If a command changes the prompt, for example by entering a configuration
mode, send it with `send_line()` and call `set_prompt(default)` again.

### Example 1. Talk to a local shell

```puppet
  # `--noediting` keeps terminal control sequences out of the output
  $pty = pty::spawn(['/bin/bash', '--norc', '--noediting'])
  # Enable debug messages on stderr
  $pty.set_debug(true)
  # Switch PTY to raw mode
  $pty.set_raw()

  # Change PS1 prompt to something we know
  $pty.send_line('export PS1="pty::io$ "')
  # Read reply and throw it away (wait 0.5 seconds for more input if any)
  $pty.read(timeout => 0.5)

  # Set the prompt to be expected by `run()` and `poll()` methods
  $pty.set_prompt(/\Rpty::io\$ /)

  # Send `hostname` command, get reply and strip any whitespace including
  # terminating '\n'
  $hostname = $pty.run('hostname').strip()
  out::verbose($hostname)

  # Type '# Hello world'. `type_line()` needs echo, which raw mode switches off.
  $pty.set_echo(true)
  out::verbose($pty.type_line('# Hello world'))
  $pty.expect(/pty::io\$ /) # Consume the prompt printed after the typed line
  $pty.set_echo(false)

  # Print current unix time and check if last digit is 0. Repeat 11 times if
  # not, waiting 1 sec before next iteration. Return unix time matching.
  $time = $pty.poll('date +"%s"', { interval => 1, limit => 11 }) |$out| {
    $out ? { /0$/ => $out.strip(), default => undef }
  }
  out::verbose($time)

  # Close IO streams and kill the process
  $pty.close()
```

### Example 2. Configure remote iDRAC via SSH

**WARNING:** Do not execute this code in your environment until you clearly
understand what it does. The module authors take no responsibility for any
damage, loss, or injury resulting from the use or inability to use this example
code. By using this example code, you acknowledge that you do so at your own
risk!

```puppet
  $targets.get_targets.parallelize |$t| {
    pty::spawn(['/usr/bin/ssh', $t.vars.get('bmc_host')]) |$bmc| {
      $bmc.set_raw()
      $bmc.expect(/^(\/[^>]+>|racadm>>)/, timeout => 60) # Wait for prompt
      $bmc.set_prompt(/\Rracadm>>/)
      $bmc.run('racadm') # Not needed on newer iDRAC but does no real harm

      [
        'set iDRAC.VirtualConsole.PluginType HTML5', # HTML5 VirtualConsole
        'set BIOS.ProcSettings.LogicalProc Disabled', # No HyperThreading
        'set BIOS.SysProfileSettings.SysProfile PerfOptimized',
      ].each |$cmd| {
        $bmc.run($cmd, timeout => 60).lest || { fail_plan("Timed out: ${cmd}") }
      }

      # Create job to setup BIOS on reboot
      $bios_setup_jid = $bmc.run('jobqueue create BIOS.Setup.1-1') ? {
        /Commit JID = JID_(\d+)/ => "JID_${1}",
        default => fail_plan('Cannot create BIOS.Setup.1-1 job'),
      }

      if $reboot {
        $bmc.run('serveraction powercycle')

        # Check the job status until regex matches or timeout happens.
        # Do 20 tries, sleeping 15 sec before next try.
        $bmc.poll("jobqueue view -i ${bios_setup_jid}", interval => 15, limit => 20) |$out, $left| {
          out::message("Waiting for ${bios_setup_jid}, ${left} attempt(s) left")
          $out ? { /Message=\[PR19:/ => $out, default => undef }
        }.lest || {
          fail_plan("Job ${bios_setup_jid} didn't succeed in time")
        }
      }
    }
  }
```

### Polling

`poll()` repeats a command until its block returns a truthy value, and returns
that value. The block gets the output and, optionally, the number of attempts
left after this one, so 0 means the last one. It makes 30 attempts 10 seconds
apart by default, and returns Undef if all of them fail. Set `limit` and
`interval` to change that. `timeout` and `keep_prompt` are passed to every
`run()`.

```puppet
  # Check up to 6 times, 5 seconds apart, until the file says `ready`
  $status = $pty.poll('cat /tmp/status', { 'limit' => 6, 'interval' => 5 }) |$out, $left| {
    out::message("Checked the status, ${left} attempt(s) left")
    $out ? { /ready/ => $out.strip(), default => undef }
  }
```

The output is Undef when an attempt times out, and `=~` fails on it. Use a
selector, as in this example, which also returns the text rather than `true`. To
skip to the next attempt use `next`, as `return` leaves the plan.

### Parallel execution

Inside `parallelize()` or `background()`, the other blocks keep running while one
waits for output, for the `poll()` interval or for a process to exit. A
block which receives output without a pause holds the others up, until the call
returns. Don't share a PTY::IO object between parallel blocks.

To fail one block of `parallelize()` and let the others finish, use
`fail_plan()`. `fail()` stops the whole plan, leaving the other blocks
unfinished.

### Prompts and patterns

`set_prompt()` and `expect()` treat a string as a regular expression,
like Puppet's `=~` does. For example, `'$ '` doesn't match a `$ ` prompt, as `$`
means the end of a line. Escape special characters, preferably in a Regexp
literal:

```puppet
  $pty.set_prompt(/\$ /)           # $
  $pty.set_prompt(/\(config\)# /)  # (config)#
```

A double-quoted string such as `"\$ "` loses the backslash before it gets to the
regular expression.

### Handling process exit

`expect()`, `run()`, `poll()` and `type_line()` fail with a
`pty/child-exited` error if the process exits while they are waiting, for
example when an SSH session drops. A plan can catch it:

```puppet
  $result = catch_errors(['pty/child-exited']) || {
    $bmc.run('getversion')
  }
  if $result =~ Error {
    out::message("Session lost: ${result.message}")
  }
```

A timeout is not an error, these methods return Undef then.

`exit_code()` and `close()` return the exit code of the process, or 128 + signal
number if it was killed by a signal. `close()` sends `TERM`, then `KILL` if the
process is still running 5 seconds later. Closing the PTY also sends `HUP`, so a
process closed while running usually reports 129 or 143.

### Timeouts

`timeout` limits the total time of `read()`, `expect()` and `run()`, however much
output keeps coming.

For `type_line()`, `timeout` is how long to wait for each typed character to be
echoed back, 30 seconds by default. Raise it for a slow console which stops
echoing while it empties its input buffer, like
`$pty.type_line($line, timeout => 120)`.

After a `run()` timeout the command may still be running. The next `run()` waits
for its prompt and discards its output before sending anything. If the prompt
doesn't come, it returns Undef without sending. Call `set_prompt()` to
stop waiting.

The same applies to the attempts of `poll()`. An attempt which follows a
timed out one sends the command again only after the old prompt has arrived. If
that prompt never arrives, or doesn't match the expected one, the remaining
attempts send nothing, whatever `limit` is.

## Migrating from 0.5.0

Version 1.0.0 renames several PTY::IO methods. The old names still work in 1.x,
with a deprecation warning.
`puts()` stays as an alias of `send_line()`, without a warning.

| Old | New |
|-----|-----|
| `set_expected_prompt()` | `set_prompt()` |
| `pwp()` | `run()` |
| `pwp_until()` | `poll()` |
| `type_in()` | `type_line()` |
| `check()` | `exit_code()` |

All but `pwp_until()` take the same arguments as before, so renaming the call is
enough.

### From `pwp_until()` to `poll()`

`poll()` takes a block instead of a pattern. Before:

```puppet
  $out = $bmc.pwp_until("jobqueue view -i ${jid}", /^Message=\[PR19:/, interval => 15, limit => 20)
```

After:

```puppet
  $out = $bmc.poll("jobqueue view -i ${jid}", interval => 15, limit => 20) |$text| {
    $text ? { /^Message=\[PR19:/ => $text, default => undef }
  }
```

Mind these differences:

* `limit` is 30 by default, not 1. To try only once, use `run()` or pass
  `limit => 1`. It has to be at least 1.
* The block is called after every attempt, with Undef if it timed out. `=~`
  fails on Undef, the selector above doesn't.
* `poll()` returns what the block returns. Return the text to get the same
  result as from `pwp_until()`.
* `pwp_until()` treats a String pattern as a regular expression, a selector
  compares it literally. Use a Regexp literal.

`interval`, `timeout` and `keep_prompt` work as before.

## Reference

For detailed information on functions and types, see [REFERENCE.md](https://github.com/jay7x/puppetbolt-pty/blob/main/REFERENCE.md).

## Development

### Updating files managed by modulesync

Files with a "Managed by modulesync" header are generated from
[voxpupuli/modulesync_config](https://github.com/voxpupuli/modulesync_config).
Don't edit them. Change the overrides in `.sync.yml` and run modulesync.

To apply a new template version or changed overrides:

```sh
git clone https://github.com/voxpupuli/modulesync_config.git
cd modulesync_config
git checkout "$(git tag --list | sort -V | tail -n1)"
bundle config set --local path .vendor
bundle install

printf -- '---\n- openbolt-pty\n' > managed_modules.yml
git clone git@github.com:jay7x/openbolt-pty.git modules/jay7x/openbolt-pty
git -C modules/jay7x/openbolt-pty switch -c modulesync-update
bundle exec msync update --offline -n jay7x -f openbolt-pty
```

`--offline` only rewrites files. Review, commit and push them from
`modules/jay7x/openbolt-pty`. Commit any `.sync.yml` change there too, since
modulesync reads it from that directory.

Review the diff for removed gems and deleted files before committing.

## License

See the LICENSE file in this repository for terms and conditions.
