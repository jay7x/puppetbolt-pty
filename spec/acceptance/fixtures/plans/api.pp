# Every method and option, as called from the Puppet language
plan pty_test::api(Array[String[1]] $device) {
  $console = $device + ['console']

  $current = pty::spawn($console, { 'prompt' => '\Rdev> ', 'debug' => false }) |$pty| {
    $banner = $pty.expect(/dev> /, timeout => 30)
    $echo_off = $pty.set_echo(false)
    $debug_off = $pty.set_debug(false)
    $run = $pty.run('echo one', timeout => 30)
    $kept = $pty.run('echo two', keep_prompt => true)
    $one_parameter = $pty.poll('status', limit => 5, interval => 0.1) |$out| {
      if $out =~ /Status=(Completed)/ { $1 }
    }
    $two_parameters = $pty.poll('echo x', { 'limit' => 3, 'interval' => 0, 'timeout' => 30, 'keep_prompt' => false }) |$out, $left| {
      if $left == 0 { "last: ${out}" }
    }
    $written = $pty.write("echo written\n")
    $after_write = $pty.expect('dev> ')
    $sent = $pty.send_line('echo sent')
    $read = $pty.read(timeout => 1, maxlen => 8)
    $alias = $pty.puts('echo puts')
    $after_puts = $pty.expect('dev> ')
    $pty.set_echo(true)
    $typed = $pty.type_line('echo typed', timeout => 30)
    $after_typed = $pty.expect('dev> ')
    $pty.set_raw()
    $pty.set_cooked()

    $results = {
      'banner'         => $banner,
      'echo_off'       => $echo_off,
      'debug_off'      => $debug_off,
      'run'            => $run,
      'keep_prompt'    => $kept,
      'one_parameter'  => $one_parameter,
      'two_parameters' => $two_parameters,
      'written'        => $written,
      'after_write'    => $after_write,
      'read'           => $read,
      'after_puts'     => $after_puts,
      'typed'          => $typed,
      'after_typed'    => $after_typed,
    }
  }

  $deprecated = pty::spawn($console, { 'raw' => true }) |$pty| {
    $pty.expect(/dev> /)
    $pty.set_expected_prompt(/\Rdev> /)
    $pty.set_cooked()

    $results = {
      'pwp'       => $pty.pwp('echo old', timeout => 30),
      'pwp_until' => $pty.pwp_until('echo until', /until/, limit => 2, interval => 0),
      'type_in'   => $pty.type_in('echo in', timeout => 30),
      'check'     => $pty.check(),
    }
  }

  return({ 'current' => $current, 'deprecated' => $deprecated })
}
