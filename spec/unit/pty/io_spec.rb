# frozen_string_literal: true

require 'spec_helper'
require 'bolt/error'
require 'bolt/executor'
require 'pty'
require 'puppet_x/pty/io'

describe 'PuppetX::PTY::IO' do
  # Real processes are used here to get the real OS behaviour on child exit
  def spawn_sh(script)
    PuppetX::PTY::IO.new.private_init(*PTY.spawn('/bin/sh', '-c', script))
  end

  def wait_for_exit(pty_io)
    sleep 0.05 until pty_io.check
  end

  let(:child_exited) do
    an_instance_of(Bolt::Error).and have_attributes(
      kind: 'pty/child-exited',
      message: a_string_starting_with('PTY child process exited while waiting for'),
    )
  end

  context 'when the child has exited' do
    let(:pty_io) { spawn_sh('printf bye; exit 3') }

    after { pty_io.close }

    it 'returns the remaining output from read(), then an empty string' do
      expect(pty_io.read('timeout' => 1)).to eq('bye')
      expect(pty_io.read('timeout' => 1)).to eq('')
    end

    it 'matches output printed before the exit' do
      expect(pty_io.expect('bye', 'timeout' => 1)).to eq('bye')
    end

    it 'raises from expect() if nothing matches' do
      expect { pty_io.expect('nomatch', 'timeout' => 1) }.to raise_error(child_exited)
    end

    it 'raises from pwp()' do
      pty_io.set_expected_prompt('nomatch')
      expect { pty_io.pwp('hello', 'timeout' => 1) }.to raise_error(child_exited)
    end

    it 'raises from pwp_until() without retrying' do
      pty_io.set_expected_prompt('nomatch')
      allow(pty_io).to receive(:sleep)
      expect { pty_io.pwp_until('hello', %r{x}, 'limit' => 3, 'timeout' => 1) }.to raise_error(child_exited)
      expect(pty_io).not_to have_received(:sleep)
    end

    it 'raises from type_in()' do
      # Give the kernel time to echo the input, which it does for an exited child too
      allow(pty_io).to receive(:next_char).and_wrap_original do |original, *args|
        sleep 0.02
        original.call(*args)
      end
      expect { pty_io.type_in('hello', 'timeout' => 1) }.to raise_error(child_exited)
    end

    it 'keeps returning the status from check() and close()' do
      wait_for_exit(pty_io)
      status = pty_io.check
      expect(status).to eq(3)
      expect(pty_io.check).to eq(status)
      expect(pty_io.close).to eq(status)
      expect(pty_io.close).to eq(status)
    end
  end

  context 'when reading the output' do
    let(:pty_io) { spawn_sh(script) }

    after { pty_io.close }

    def elapsed
      start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      yield
      Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
    end

    context 'with a silent child after some output' do
      let(:script) { 'printf "one two"; sleep 5' }

      it 'keeps the output for read() after an expect() timeout' do
        expect(pty_io.expect('nomatch', 'timeout' => 0.5)).to be_nil
        expect(pty_io.read('timeout' => 0.1)).to eq('one two')
      end

      it 'keeps the output following the match' do
        expect(pty_io.expect('one', 'timeout' => 1)).to eq('one')
        expect(pty_io.read('timeout' => 0.5)).to eq(' two')
      end

      it 'rejects a zero maxlen' do
        expect { pty_io.read('maxlen' => 0) }.to raise_error(ArgumentError)
      end
    end

    context 'with slow endless output' do
      let(:script) { 'while :; do printf .; sleep 0.2; done' }

      it 'limits the total time of expect()' do
        expect(elapsed { pty_io.expect('nomatch', 'timeout' => 1) }).to be < 2
      end
    end

    context 'with fast endless output' do
      let(:script) { 'exec yes' }

      it 'limits the total time of read()' do
        expect(elapsed { pty_io.read('timeout' => 0.5) }).to be < 2
      end
    end

    context 'with a split UTF-8 character' do
      let(:script) { 'printf "\\303"; sleep 0.3; printf "\\251"; sleep 5' }

      it 'joins it' do
        expect(pty_io.read('timeout' => 1, 'maxlen' => 1)).to eq('é')
      end
    end

    context 'with an invalid byte' do
      let(:script) { 'printf "a\\377b"; sleep 5' }

      it 'replaces it' do
        expect(pty_io.expect('b', 'timeout' => 1)).to eq("a\uFFFDb")
      end
    end
  end

  context 'when pwp() has timed out' do
    let(:pty_io) do
      spawn_sh('stty -echo; printf "P> "; while read -r c; do eval "$c"; printf "P> "; done').tap do |io|
        io.expect('P> ', 'timeout' => 2)
        io.set_expected_prompt('P> ')
        io.pwp('sleep 1; echo first', 'timeout' => 0.2)
      end
    end

    after { pty_io.close }

    it 'discards the late output' do
      expect(pty_io.pwp('echo second', 'timeout' => 3).strip).to eq('second')
      expect(pty_io.pwp('echo third', 'timeout' => 3).strip).to eq('third')
    end

    it 'sends nothing until the late prompt comes' do
      allow(pty_io).to receive(:puts).and_call_original
      expect(pty_io.pwp('echo second', 'timeout' => 0.1)).to be_nil
      expect(pty_io).not_to have_received(:puts)
    end

    it 'accepts the late prompt being read by the caller' do
      expect(pty_io.read('timeout' => 1.5)).to include('first')
      expect(pty_io.pwp('echo second', 'timeout' => 3).strip).to eq('second')
    end
  end

  context 'when the child is killed or stopped' do
    let(:pty_io) { spawn_sh(script) }

    after { pty_io.close }

    context 'with a child killed by a signal' do
      let(:script) { 'kill -TERM $$' }

      it 'returns 128 + signal number' do
        wait_for_exit(pty_io)
        expect(pty_io.check).to eq(128 + Signal.list['TERM'])
        expect(pty_io.close).to eq(128 + Signal.list['TERM'])
      end
    end

    context 'with a child ignoring TERM and HUP' do
      let(:script) { 'trap "" TERM HUP; echo ready; exec sleep 30' }

      it 'kills it on close()' do
        allow(pty_io).to receive(:kill_timeout).and_return(0.5)
        pty_io.expect('ready', 'timeout' => 2)
        expect(pty_io.close).to eq(128 + Signal.list['KILL'])
      end
    end

    context 'with a stopped child' do
      let(:script) { 'echo ready; kill -STOP $$; exit 3' }

      it 'treats it as alive' do
        allow(pty_io).to receive(:kill_timeout).and_return(0.5)
        pty_io.expect('ready', 'timeout' => 2)
        sleep 0.2
        expect(pty_io.check).to be_nil
      end
    end
  end

  context 'when a late prompt arrives in two halves' do
    let(:script) do
      'stty -echo; printf "P>> "; read -r c; sleep 1; printf "P>"; sleep 1; printf "> "; ' \
        'while read -r c; do eval "$c"; printf "P>> "; done'
    end
    let(:pty_io) do
      spawn_sh(script).tap do |io|
        io.expect('P>> ', 'timeout' => 2)
        io.set_expected_prompt('P>> ')
        io.pwp('slow', 'timeout' => 0.2)
      end
    end

    after { pty_io.close }

    it 'notices it when the caller reads both halves' do
      expect(pty_io.read('timeout' => 1.3)).to eq('P>')
      expect(pty_io.read('timeout' => 1.5)).to eq('> ')
      expect(pty_io.pwp('echo second', 'timeout' => 2).strip).to eq('second')
    end

    it 'notices it when the caller reads the first half only' do
      expect(pty_io.read('timeout' => 1.3)).to eq('P>')
      expect(pty_io.pwp('echo second', 'timeout' => 3).strip).to eq('second')
    end
  end

  context 'when running in a parallel plan' do
    let(:executor) { instance_double(Bolt::Executor, in_parallel?: true) }
    let(:pty_io) { spawn_sh(script) }
    let(:script) { 'sleep 0.5; echo done; sleep 5' }

    before do
      allow(executor).to receive(:run_in_thread).and_yield
      allow(Puppet).to receive(:lookup).and_call_original
      allow(Puppet).to receive(:lookup).with(:bolt_executor).and_return(executor)
      allow(pty_io).to receive(:kill_timeout).and_return(0.5)
    end

    after { pty_io.close }

    it 'yields the fiber while waiting for the output' do
      expect(pty_io.expect('done', 'timeout' => 3)).to eq('done')
      expect(executor).to have_received(:run_in_thread).once
    end

    it 'returns nil on timeout' do
      expect(pty_io.expect('nomatch', 'timeout' => 0.3)).to be_nil
    end

    it 'yields the fiber while pwp_until() sleeps' do
      allow(pty_io).to receive_messages(pwp: 'no', sleep: nil)
      pty_io.pwp_until('cmd', %r{yes}, 'limit' => 2, 'interval' => 7)
      expect(executor).to have_received(:run_in_thread).once
      expect(pty_io).to have_received(:sleep).with(7)
    end

    context 'with output which is there already' do
      let(:script) { 'echo done; sleep 5' }

      it 'keeps the fiber' do
        expect(pty_io.expect('done', 'timeout' => 3)).to eq('done')
        expect(executor).not_to have_received(:run_in_thread)
      end
    end

    context 'with a child ignoring TERM and HUP' do
      let(:script) { 'trap "" TERM HUP; echo done; exec sleep 30' }

      it 'yields the fiber while close() waits' do
        pty_io.expect('done', 'timeout' => 3)
        expect(pty_io.close).to eq(128 + Signal.list['KILL'])
        expect(executor).to have_received(:run_in_thread).once
      end
    end
  end

  context 'when pwp_until() repeats the command' do
    let(:pty_io) { PuppetX::PTY::IO.new }
    let(:opts) { { 'limit' => 3, 'interval' => 7, 'keep_prompt' => true } }

    before do
      allow(pty_io).to receive(:pwp).and_return('no')
      allow(pty_io).to receive(:sleep)
    end

    it 'sleeps between the attempts only' do
      expect(pty_io.pwp_until('cmd', %r{yes}, opts)).to be_nil
      expect(pty_io).to have_received(:pwp).exactly(3).times
      expect(pty_io).to have_received(:sleep).with(7).twice
    end

    it 'leaves the options hash intact' do
      expect { pty_io.pwp_until('cmd', %r{yes}, opts) }.not_to(change { opts })
    end
  end

  context 'when type_in() waits for the echo' do
    let(:pty_io) do
      spawn_sh(script).tap { |io| io.expect('ready', 'timeout' => 2) }
    end

    before { allow(pty_io).to receive(:read) } # No need to flush the input here

    after { pty_io.close }

    context 'with a slow console' do
      let(:script) { 'stty -echo -icanon; echo ready; sleep 1; exec cat' }

      it 'waits for the echo up to the timeout' do
        expect(pty_io.type_in('hello', 'timeout' => 5)).to eq('hello')
      end

      it 'returns nil when the timeout expires' do
        expect(pty_io.type_in('hello', 'timeout' => 0.2)).to be_nil
      end
    end

    context 'with endless output and no echo' do
      let(:script) { 'stty -echo; echo ready; exec yes' }

      it 'returns nil when the timeout expires' do
        expect(pty_io.type_in('zzz', 'timeout' => 0.5)).to be_nil
      end
    end
  end

  context 'when the child is alive but silent' do
    let(:pty_io) { spawn_sh('sleep 5') }

    after { pty_io.close }

    it 'returns nil from expect() on timeout' do
      expect(pty_io.expect('nomatch', 'timeout' => 1)).to be_nil
    end

    it 'can be closed twice' do
      status = pty_io.close
      expect(pty_io.close).to eq(status)
    end
  end

  context 'with options set to undef' do
    let(:pty_io) { spawn_sh('stty -echo; printf "P> "; while read -r c; do eval "$c"; printf "P> "; done') }
    let(:opts) { { 'timeout' => nil } }

    after { pty_io.close }

    it 'uses the defaults' do
      expect(pty_io.expect('P> ', opts)).to eq('P> ')
      pty_io.set_expected_prompt('P> ')
      expect(pty_io.pwp('echo hi', opts).strip).to eq('hi')
      expect(pty_io.read('timeout' => nil, 'maxlen' => nil)).to eq('')
      pty_io.set_echo(true)
      expect(pty_io.type_in('echo', opts)).to eq('echo')
    end
  end

  context 'with a prompt using a lookahead' do
    let(:pty_io) { spawn_sh('printf "hi\\nP> "; sleep 5') }

    after { pty_io.close }

    it 'strips the prompt' do
      pty_io.set_expected_prompt('P>(?= )')
      allow(pty_io).to receive(:puts)
      expect(pty_io.pwp('cmd', 'timeout' => 2)).to eq("hi\r\n")
    end
  end
end
