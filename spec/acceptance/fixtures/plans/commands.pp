# How the command, its environment and its encoding reach the process
plan pty_test::commands(Array[String[1]] $device) {
  $array = pty::spawn($device + ['args', 'a b', '$HOME; echo no']) |$pty| { $pty.read() }

  $string = pty::spawn("${device.join(' ')} args one && echo two") |$pty| { $pty.read() }

  $env = pty::spawn($device + ['env', 'FOO', 'HOME'], { 'env' => { 'FOO' => 'a b; c', 'HOME' => undef } }) |$pty| {
    $pty.read()
  }

  $encoding = pty::spawn($device + ['console'], { 'encoding' => 'ISO-8859-1', 'prompt' => /\Rdev> / }) |$pty| {
    $pty.expect(/dev> /)
    $results = { 'received' => $pty.run('latin1'), 'sent' => $pty.run('hex é') }
  }

  return({ 'array' => $array, 'string' => $string, 'env' => $env, 'encoding' => $encoding })
}
