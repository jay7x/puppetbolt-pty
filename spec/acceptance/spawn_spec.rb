# frozen_string_literal: true

require 'spec_helper_acceptance'

# When the `stamp` command of the fake device has started and ended
def stamps(output)
  %w[start end].map { |key| Float(output[%r{#{key}=([\d.]+)}, 1]) }
end

def overlap?(*outputs)
  starts, ends = outputs.map { |output| stamps(output) }.transpose
  starts.max < ends.min
end

describe 'pty::spawn' do
  before(:context) do
    Dir['spec/acceptance/fixtures/plans/*.pp'].each do |plan|
      scp_to(default, plan, '/root/pty_test/plans/')
    end
    scp_to(default, 'spec/acceptance/fixtures/device.rb', '/root/pty_test/files/')
  end

  it 'terminates the process after the block, or on close()' do
    result = bolt_plan_run('forms')

    expect(result).to include(
      'block_result' => true,
      'left_after_block' => false,
      'left_after_failure' => false,
      'reply' => a_string_including('hello'),
      'running' => nil,
      'closed' => an_instance_of(Integer),
    )
  end

  it 'accepts every method and option from a plan' do
    result = bolt_plan_run('api')

    aggregate_failures do
      expect(result['current']).to include(
        'banner' => a_string_ending_with('dev> '),
        'echo_off' => false,
        'debug_off' => false,
        'run' => 'one',
        'keep_prompt' => "two\r\ndev> ",
        'one_parameter' => 'Completed',
        'two_parameters' => 'last: x',
        'written' => 13,
        'after_write' => a_string_including('written'),
        'read' => a_string_including('sent'),
        'after_puts' => a_string_including('puts'),
        'typed' => 'echo typed',
        'after_typed' => a_string_including('typed'),
      )
      expect(result['deprecated']).to include(
        'pwp' => a_string_including('old'),
        'pwp_until' => a_string_including('until'),
        'type_in' => 'echo in',
        'check' => nil,
      )
    end
  end

  it 'gets through a login, a colored prompt and a pager' do
    result = bolt_plan_run('dialog')

    aggregate_failures do
      expect(result['login']['output']).not_to include('s3cret')
      expect(result['login']['reply']).to include('in')
      expect(result['color']).to include('colored')
      expect(result['pager']['first']).to include('line 2')
      expect(result['pager']['rest']).to include('line 3')
      expect(result['pager']['next']).to include('next')
    end
  end

  it 'raises an error catch_errors() can catch when the process exits' do
    expect(bolt_plan_run('child_exit')).to eq('kind' => 'pty/child-exited', 'exit_code' => 3)
  end

  it 'runs sessions at the same time in parallelize and background' do
    result = bolt_plan_run('parallel')

    aggregate_failures do
      expect(result['broken']).to eq('pty/child-exited')
      expect(overlap?(result['first'], result['last'])).to be(true)
      expect(overlap?(result['background'], result['foreground'])).to be(true)
    end
  end

  it 'passes the command, environment and encoding to the process' do
    result = bolt_plan_run('commands')

    aggregate_failures do
      expect(result['array']).to include('["a b", "$HOME; echo no"]')
      expect(result['string']).to include('["one"]', 'two')
      expect(result['env']).to include('FOO=a b; c', 'HOME=(unset)')
      expect(result['encoding']['received']).to include('für')
      expect(result['encoding']['sent']).to include('hex=e9')
    end
  end

  it 'is refused in apply()' do
    expect(bolt_plan_run('in_apply')).to include('pty::spawn')
  end
end
