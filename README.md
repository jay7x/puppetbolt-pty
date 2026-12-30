# `pty` Puppet Bolt module

## Table of Contents

1. [Description](#description)
1. [Usage](#usage)
1. [Reference](#reference)

## Description

The module provides resources to spawn a command on a PTY and to interact with
it from Puppet DSL.

## Usage

Use `pty::spawn()` function in a Bolt plan to spawn a command on a newly
allocated PTY. In a block form, this function yields a PTY::IO object as a
block parameter. When the function has no block, it'll return a PTY::IO object.
Use the PTY::IO object to interact with the process spawned.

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
* `prompt`: the prompt to expect, like `set_expected_prompt()`. With `default`
  it's detected (but see WARNING about prompt detection below!)

```puppet
  pty::spawn(['/bin/bash', '--norc', '--noediting'], { 'raw' => true, 'prompt' => default }) |$pty| {
    $pty.pwp('hostname').strip()
  }
```

### Prompt detection

**WARNING:** Detecting the prompt sends Enter. `set_expected_prompt(default)`
does it right away, and `'prompt' => default` on the first `pwp()`. Finish
logging in with `expect()` and `puts()` before that. At a password prompt, Enter
submits an empty password, which may be detected as the prompt and can count
towards account lockout.

Enter is sent until two replies in a row end with the same line, which takes a
couple of seconds. That line is then expected literally at the start of a line.
If no prompt is detected in 10 seconds, it fails with a
`pty/prompt-not-detected` error.

Use an explicit regular expression if the prompt has a changing part, such as a
clock. If a command changes the prompt, for example by entering a configuration
mode, send it with `puts()` and call `set_expected_prompt(default)` again.

### Example 1. Talk to a local shell

```puppet
  # `--noediting` keeps terminal control sequences out of the output
  $pty = pty::spawn(['/bin/bash', '--norc', '--noediting'])
  # Enable debug messages on stderr
  $pty.set_debug(true)
  # Switch PTY to raw mode
  $pty.set_raw()

  # Change PS1 prompt to something we know
  $pty.puts('export PS1="pty::io$ "')
  # Read reply and throw it away (wait 0.5 second for more input if any)
  $pty.read(timeout => 0.5)

  # Set the prompt to be expected by `pwp()` and `pwp_until()` methods
  $pty.set_expected_prompt(/\Rpty::io\$ /)

  # Send `hostname` command, get reply and strip any whitespace including
  # terminating '\n'
  $hostname = $pty.pwp('hostname').strip()
  out::verbose($hostname)

  # Type '# Hello world'. `type_in()` needs echo, which raw mode switches off.
  $pty.set_echo(true)
  out::verbose($pty.type_in('# Hello world'))
  $pty.expect(/pty::io\$ /) # Consume the prompt printed after the typed line
  $pty.set_echo(false)

  # Print current unix time and check if last digit is 0. Repeat 11 times if
  # not, waiting 1 sec before next iteration. Return unix time matching.
  $time = $pty.pwp_until('date +"%s"', /0$/, { interval => 1, limit => 11 }).strip()
  out::verbose($time)

  # Close IO streams and kill the process
  $pty.close()
```

### Example 2. Configure remote iDRAC via SSH

**WARNING:** Do not execute this code in your environment until you clearly
understand what it does. The module authors takes no responsibility for any
damage, loss, or injury resulting from the use or inability to use this example
code. By using this example code, you acknowledge that you do so at your own
risk!

```puppet
  $targets.get_targets.parallelize |$t| {
    pty::spawn(['/usr/bin/ssh', $t.vars.get('bmc_host')]) |$bmc| {
      $bmc.set_raw()
      $bmc.expect(/^(\/[^>]+>|racadm>>)/, timeout => 60) # Wait for prompt
      $bmc.set_expected_prompt(/\Rracadm>>/)
      $bmc.pwp('racadm') # Not needed on newer iDRAC but does no real harm

      [
        'set iDRAC.VirtualConsole.PluginType HTML5', # HTML5 VirtualConsole
        'set BIOS.ProcSettings.LogicalProc Disabled', # No HyperThreading
        'set BIOS.SysProfileSettings.SysProfile PerfOptimized',
      ].each |$cmd| {
        $bmc.pwp($cmd, timeout => 60).lest || { fail_plan("Timed out: ${cmd}") }
      }

      # Create job to setup BIOS on reboot
      $bios_setup_jid = $bmc.pwp('jobqueue create BIOS.Setup.1-1') ? {
        /Commit JID = JID_(\d+)/ => "JID_${1}",
        default => fail_plan('Cannot create BIOS.Setup.1-1 job'),
      }

      if $reboot {
        $bmc.pwp('serveraction powercycle')

        # Check the job status until regex matches or timeout happens.
        # Do 20 tries, sleeping 15 sec before next try.
        $bmc.pwp_until("jobqueue view -i ${bios_setup_jid}", /^Message=\[PR19:/, interval => 15, limit => 20).lest || {
          fail_plan("Job ${bios_setup_jid} doesn't succeed in time")
        }
      }
    }
  }
```

### Parallel execution

Inside `parallelize()` or `background()`, the other blocks keep running while one
waits for output, for the `pwp_until()` interval or for a process to exit. A
block which receives output without a pause holds the others up, until the call
returns. Don't share a PTY::IO object between parallel blocks.

To fail one block of `parallelize()` and let the others finish, use
`fail_plan()`. `fail()` stops the whole plan, leaving the other blocks
unfinished.

### Prompts and patterns

`set_expected_prompt()` and `expect()` treat a string as a regular expression,
like Puppet's `=~` does. For example, `'$ '` doesn't match a `$ ` prompt, as `$`
means the end of a line. Escape special characters, preferably in a Regexp
literal:

```puppet
  $pty.set_expected_prompt(/\$ /)           # $
  $pty.set_expected_prompt(/\(config\)# /)  # (config)#
```

A double-quoted string such as `"\$ "` loses the backslash before it gets to the
regular expression.

### Handling process exit

`expect()`, `pwp()`, `pwp_until()` and `type_in()` fail with a
`pty/child-exited` error if the process exits while they are waiting, for
example when an SSH session drops. A plan can catch it:

```puppet
  $result = catch_errors(['pty/child-exited']) || {
    $bmc.pwp('getversion')
  }
  if $result =~ Error {
    out::message("Session lost: ${result.message}")
  }
```

A timeout is not an error, these methods return Undef then.

`check()` and `close()` return the exit code of the process, or 128 + signal
number if it was killed by a signal. `close()` sends `TERM`, then `KILL` if the
process is still running 5 seconds later. Closing the PTY also sends `HUP`, so a
process closed while running usually reports 129 or 143.

### Timeouts

`timeout` limits the total time of `read()`, `expect()` and `pwp()`, however much
output keeps coming.

For `type_in()`, `timeout` is how long to wait for each typed character to be
echoed back, 30 seconds by default. Raise it for a slow console which stops
echoing while it empties its input buffer, like
`$pty.type_in($line, timeout => 120)`.

After a `pwp()` timeout the command may still be running. The next `pwp()` waits
for its prompt and discards its output before sending anything. If the prompt
doesn't come, it returns Undef without sending. Call `set_expected_prompt()` to
stop waiting.

The same applies to the retries of `pwp_until()`. An attempt which follows a
timed out one sends the command again only after the old prompt has arrived. If
that prompt never arrives, or doesn't match the expected one, the remaining
attempts send nothing, whatever `limit` is.

## Reference

For detailed information on functions and types, see [REFERENCE.md](https://github.com/jay7x/puppetbolt-pty/blob/main/REFERENCE.md).

## License

See the LICENSE file in this repository for terms and conditions.
