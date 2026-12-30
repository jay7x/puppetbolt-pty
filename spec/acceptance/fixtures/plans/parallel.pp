# Several sessions at once
plan pty_test::parallel(Array[String[1]] $device) {
  $console = $device + ['console']
  $options = { 'prompt' => /\Rdev> / }

  $parallel = ['first', 'broken', 'last'].parallelize |$name| {
    catch_errors() || {
      pty::spawn($console, $options) |$pty| {
        $pty.expect(/dev> /)
        if $name == 'broken' { $pty.run('reboot') }
        $pty.run('stamp 3', timeout => 30)
      }
    }
  }

  $future = background() || {
    pty::spawn($console, $options) |$pty| {
      $pty.expect(/dev> /)
      $pty.run('stamp 3', timeout => 30)
    }
  }
  $foreground = pty::spawn($console, $options) |$pty| {
    $pty.expect(/dev> /)
    $pty.run('stamp 3', timeout => 30)
  }

  return({
    'first'      => $parallel[0],
    'broken'     => $parallel[1].kind,
    'last'       => $parallel[2],
    'background' => wait($future)[0],
    'foreground' => $foreground,
  })
}
