# Block and non-block forms, and what's left running after them
plan pty_test::forms(Array[String[1]] $device) {
  $console = $device + ['console']
  $options = { 'prompt' => /\Rdev> / }

  $block = pty::spawn($console, $options) |$pty| {
    $pty.expect(/dev> /)
    $pty.run('pid') =~ /pid=(\d+)/
    $seen = { 'pid' => $1, 'alive' => file::exists("/proc/${1}") }
  }

  $failure = catch_errors() || {
    pty::spawn($console, $options) |$pty| {
      $pty.expect(/dev> /)
      $pty.run('pid') =~ /pid=(\d+)/
      fail_plan($1)
    }
  }

  $pty = pty::spawn($console, $options)
  $pty.expect(/dev> /)
  $reply = $pty.run('echo hello')
  $running = $pty.exit_code()
  $closed = $pty.close()

  return({
    'block_result'        => $block['alive'],
    'left_after_block'    => file::exists("/proc/${block['pid']}"),
    'left_after_failure'  => file::exists("/proc/${failure.msg}"),
    'reply'               => $reply,
    'running'             => $running,
    'closed'              => $closed,
  })
}
