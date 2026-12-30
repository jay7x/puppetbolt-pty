# The dialogs a device can require
plan pty_test::dialog(Array[String[1]] $device) {
  $login = pty::spawn($device + ['login']) |$pty| {
    $pty.expect('\(yes/no\)\? ')
    $pty.send_line('yes')
    $pty.expect('Password: ')
    $pty.send_line('s3cret')
    $output = $pty.expect(/dev> /)
    $pty.set_prompt(default)
    $results = { 'output' => $output, 'reply' => $pty.run('echo in') }
  }

  $color = pty::spawn($device + ['color'], { 'prompt' => default }) |$pty| {
    $pty.run('echo colored')
  }

  $pager = pty::spawn($device + ['console'], { 'prompt' => /\Rdev> / }) |$pty| {
    $pty.expect(/dev> /)
    $pty.send_line('pager')
    $first = $pty.expect('--More--')
    $pty.write(' ')
    $results = { 'first' => $first, 'rest' => $pty.expect(/\Rdev> /), 'next' => $pty.run('echo next') }
  }

  return({ 'login' => $login, 'color' => $color, 'pager' => $pager })
}
