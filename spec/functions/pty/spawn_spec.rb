# frozen_string_literal: true

require 'spec_helper'
require 'bolt_spec/bolt_context'
require 'pty'
require_relative '../../../lib/puppet_x/pty/io'

describe 'pty::spawn' do
  let(:pty_io) { PuppetX::PTY::IO.new }
  let(:command) { ['/nonexistent', '1', '2', '3'] }
  let(:input) { instance_double(StringIO) }
  let(:output) { instance_double(StringIO) }
  let(:pid) { 123_456 }

  include BoltSpec::BoltContext

  # This function should always be tested in the Bolt context
  around do |example|
    in_bolt_context do
      example.run
    end
  end

  context 'in non-block form' do
    context 'with a mocked PTY' do
      before do
        allow(PuppetX::PTY::IO).to receive(:new).and_return(pty_io)
        allow(PTY).to receive(:spawn).and_return([input, output, pid])
      end

      it 'runs successfully' do
        is_expected.to run.with_params(command).and_return(pty_io)
        expect(PTY).to have_received(:spawn).with({}, ['/nonexistent', '/nonexistent'], '1', '2', '3')
      end

      it 'passes a string command as is, for the shell to run' do
        is_expected.to run.with_params('echo a; echo b').and_return(pty_io)
        expect(PTY).to have_received(:spawn).with({}, 'echo a; echo b')
      end

      it 'applies the session options' do
        allow(pty_io).to receive(:set_debug)
        allow(pty_io).to receive(:set_raw)
        allow(pty_io).to receive(:set_expected_prompt)
        options = { 'debug' => true, 'raw' => true, 'prompt' => '> ' }
        is_expected.to run.with_params('env', options).and_return(pty_io)
        expect(pty_io).to have_received(:set_debug).with(true)
        expect(pty_io).to have_received(:set_raw)
        expect(pty_io).to have_received(:set_expected_prompt).with(%r{> })
      end

      it 'leaves the default prompt to be detected later' do
        allow(pty_io).to receive(:detect_prompt_later)
        allow(pty_io).to receive(:set_expected_prompt)
        is_expected.to run.with_params('env', { 'prompt' => :default }).and_return(pty_io)
        expect(pty_io).to have_received(:detect_prompt_later)
        expect(pty_io).not_to have_received(:set_expected_prompt)
      end

      it 'changes nothing for unset options' do
        allow(pty_io).to receive(:set_debug)
        allow(pty_io).to receive(:set_raw)
        allow(pty_io).to receive(:set_expected_prompt)
        options = { 'debug' => nil, 'raw' => nil, 'prompt' => nil }
        is_expected.to run.with_params('env', options).and_return(pty_io)
        expect(pty_io).not_to have_received(:set_debug)
        expect(pty_io).not_to have_received(:set_raw)
        expect(pty_io).not_to have_received(:set_expected_prompt)
      end

      it 'rejects a bad prompt regex before spawning' do
        is_expected.to run.with_params('env', { 'prompt' => '(' }).and_raise_error(RegexpError)
        expect(PTY).not_to have_received(:spawn)
      end

      it 'passes the environment variables' do
        env = { 'FOO' => 'bar', 'HOME' => nil }
        is_expected.to run.with_params('env', { 'env' => env }).and_return(pty_io)
        expect(PTY).to have_received(:spawn).with(env, 'env')
      end
    end

    it 'does not run a single-element command through the shell' do
      is_expected.to run.with_params(['echo a; echo b']).and_raise_error(Errno::ENOENT)
    end

    it 'rejects an unknown option' do
      is_expected.to run.with_params('env', { 'environment' => {} }).and_raise_error(ArgumentError)
    end

    it 'rejects an empty command' do
      is_expected.to run.with_params([]).and_raise_error(ArgumentError)
      is_expected.to run.with_params('').and_raise_error(ArgumentError)
    end
  end
end
