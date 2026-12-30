# frozen_string_literal: true

require 'spec_helper'
require 'puppet_pal'
require 'puppet_x/pty/io'

describe 'PTY::IO data type' do
  # The signatures as Puppet sees them, keyed by the method name
  let(:functions) do
    Puppet[:tasks] = true
    modules = File.expand_path('../../fixtures/modules', __dir__)
    Puppet::Pal.in_tmp_environment('signatures', modulepath: [modules]) do |pal|
      pal.with_script_compiler { |compiler| compiler.type('PTY::IO').functions }
    end
  end

  def accepts?(name, *args)
    functions[name].type.callable_with?(args)
  end

  it 'declares all public methods' do
    public_methods = PuppetX::PTY::IO.public_instance_methods(false) - %i[private_init detect_prompt_later]
    expect(functions.keys).to include(*public_methods.map(&:to_s))
  end

  it 'requires a block in poll(), with one or two parameters' do
    type = functions['poll'].type
    expect(type.callable_with?(['x'])).to be(false)
    expect(type.block_type).not_to be_nil
  end

  {
    'read' => [], 'expect' => ['x'], 'run' => ['x'], 'pwp' => ['x'], 'pwp_until' => %w[x y], 'type_line' => ['x'],
    'type_in' => ['x'],
  }.each do |name, args|
    it "accepts only non-negative or undef timeouts in #{name}()" do
      [0, 1.5, nil].each { |t| expect(accepts?(name, *args, { 'timeout' => t })).to be(true) }
      [-1, -1.5].each { |t| expect(accepts?(name, *args, { 'timeout' => t })).to be(false) }
    end
  end
end
