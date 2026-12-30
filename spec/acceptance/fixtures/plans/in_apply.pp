# pty::spawn() is for plans only
plan pty_test::in_apply(Array[String[1]] $device) {
  $result = apply('localhost', '_catch_errors' => true) {
    $pty = pty::spawn($device + ['console'])
  }

  return($result.first.error.msg)
}
