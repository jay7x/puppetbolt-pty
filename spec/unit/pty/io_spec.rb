# frozen_string_literal: true

require 'spec_helper'
require 'bolt/error'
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
      expect { pty_io.type_in('hello', 'timeout' => 1) }.to raise_error(child_exited)
    end

    it 'keeps returning the status from check() and close()' do
      wait_for_exit(pty_io)
      status = pty_io.check
      expect(status).to eq(3 << 8)
      expect(pty_io.check).to eq(status)
      expect(pty_io.close).to eq(status)
      expect(pty_io.close).to eq(status)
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
end
