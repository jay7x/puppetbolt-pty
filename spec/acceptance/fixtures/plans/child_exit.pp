# The device goes away in the middle of a command
plan pty_test::child_exit(Array[String[1]] $device) {
  return(pty::spawn($device + ['console'], { 'prompt' => /\Rdev> / }) |$pty| {
    $pty.expect(/dev> /)
    $error = catch_errors(['pty/child-exited']) || { $pty.run('reboot') }
    $results = { 'kind' => $error.kind, 'exit_code' => $pty.exit_code() }
  })
}
