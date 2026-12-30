# OpenBolt is the controller which runs the test plans
package { 'openbolt':
  ensure => 'installed',
}

file { ['/root/pty_test', '/root/pty_test/files', '/root/pty_test/plans']:
  ensure => 'directory',
}

file { '/root/pty_test/bolt-project.yaml':
  ensure  => 'file',
  content => "---\nname: pty_test\nmodulepath: /etc/puppetlabs/code/environments/production/modules\n",
}
