# frozen_string_literal: true

require 'json'
require 'shellwords'

# Run a test plan against the fake device and return its parsed result
def bolt_plan_run(name)
  params = { 'device' => ['/opt/puppetlabs/bolt/bin/ruby', '/root/pty_test/files/device.rb'] }
  command = ['bolt', 'plan', 'run', "pty_test::#{name}", '--project', '/root/pty_test',
             '--format', 'json', '--params', params.to_json,]
  JSON.parse(shell(command.shelljoin).stdout)
end
