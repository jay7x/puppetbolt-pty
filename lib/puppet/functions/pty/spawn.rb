# frozen_string_literal: true

require 'pty'
require 'puppet_x/pty/io'

# @summary
#   Spawns the specified command on a newly allocated pty
#
# Spawns the specified command on a newly allocated pty.
#
# **NOTE:** This function is designed to be used in a Bolt plan (not available
# in `apply()` block). See PTY::IO DataType documentation for more details.
#
Puppet::Functions.create_function(:'pty::spawn') do
  # Spawns the specified command on a newly allocated pty (block form).
  #
  # @param cmd
  #   Either an array of the program and its arguments, run without a shell, or
  #   a command line string, run by the shell if it uses shell syntax.
  # @param opts
  #   Options hash.
  # @option opts [Hash] env Environment variables to set for the command, on top of the
  #   inherited ones. Undef value removes a variable.
  # @option opts [String] encoding Encoding used by the command or device, e.g.
  #   `ISO-8859-1` or `CP866`, `UTF-8` by default. It has to be ASCII compatible.
  #   The plan still sends and receives UTF-8 strings.
  # @option opts [Boolean] debug Enable debug messages on stderr, as `set_debug(true)` does.
  # @option opts [Boolean] raw Switch the pty to raw mode, as `set_raw()` does.
  # @option opts [Regexp, String[1], Default] prompt The prompt to expect, as with
  #   `set_expected_prompt()`. With `default` it's detected by the first `pwp()`,
  #   which sends Enter for that, so log in before it.
  # @param block
  #   The code block, that is using PTY::IO object yielded to talk to the
  #   command executed. The process executed is terminated on block exit (see
  #   `close()` of PTY::IO).
  # @return Block result.
  #
  # @example Spawn a shell and get the hostname
  #   pty::spawn(['/bin/bash', '--norc', '--noediting']) |$pty| {
  #     $pty.set_raw()
  #     $pty.puts('export PS1="pty::io$ "')
  #     $pty.read()
  #     $pty.set_expected_prompt(/\Rpty::io\$ /)
  #     $hostname = $pty.pwp('hostname').strip()
  #   }
  #
  dispatch :spawn_with_block do
    param 'Variant[String[1], Array[String[1], 1]]', :cmd
    optional_param 'Struct[{env => Optional[Hash[String[1], Optional[String]]], encoding => Optional[String[1]], debug => Optional[Boolean], raw => Optional[Boolean], prompt => Optional[Variant[Regexp, String[1], Default]]}]', :opts
    block_param 'Callable[PTY::IO]', :block
    return_type 'Any'
  end

  # Spawns the specified command on a newly allocated pty (non-block form).
  #
  # @param cmd
  #   Either an array of the program and its arguments, run without a shell, or
  #   a command line string, run by the shell if it uses shell syntax.
  # @param opts
  #   Options hash.
  # @option opts [Hash] env Environment variables to set for the command, on top of the
  #   inherited ones. Undef value removes a variable.
  # @option opts [String] encoding Encoding used by the command or device, e.g.
  #   `ISO-8859-1` or `CP866`, `UTF-8` by default. It has to be ASCII compatible.
  #   The plan still sends and receives UTF-8 strings.
  # @option opts [Boolean] debug Enable debug messages on stderr, as `set_debug(true)` does.
  # @option opts [Boolean] raw Switch the pty to raw mode, as `set_raw()` does.
  # @option opts [Regexp, String[1], Default] prompt The prompt to expect, as with
  #   `set_expected_prompt()`. With `default` it's detected by the first `pwp()`,
  #   which sends Enter for that, so log in before it.
  # @return The PTY::IO object.
  #
  # @example Spawn a shell and get the hostname
  #   $pty = pty::spawn(['/bin/bash', '--norc', '--noediting'])
  #   $pty.set_raw()
  #   $pty.puts('export PS1="pty::io$ "')
  #   $pty.read()
  #   $pty.set_expected_prompt(/\Rpty::io\$ /)
  #   $hostname = $pty.pwp('hostname').strip()
  #   $pty.close()
  #
  dispatch :spawn do
    param 'Variant[String[1], Array[String[1], 1]]', :cmd
    optional_param 'Struct[{env => Optional[Hash[String[1], Optional[String]]], encoding => Optional[String[1]], debug => Optional[Boolean], raw => Optional[Boolean], prompt => Optional[Variant[Regexp, String[1], Default]]}]', :opts
    return_type 'PTY::IO'
  end

  def spawn_with_block(cmd, opts = {})
    pty_io = spawn(cmd, opts)
    yield pty_io
  ensure
    pty_io&.close
  end

  def spawn(cmd, opts = {})
    fail_if_not_in_plan

    # A lone string is run by the shell, the [path, argv0] form never is
    argv = cmd.is_a?(String) ? [cmd] : [[cmd.first, cmd.first], *cmd.drop(1)]
    codec = PuppetX::PTY::Codec.new(opts['encoding']) # A bad name must fail before spawning
    prompt = opts['prompt']
    prompt = Regexp.new(prompt) if prompt.is_a?(String) # So must a bad regex
    (input, output, pid) = PTY.spawn(opts['env'] || {}, *argv)
    pty_io = PuppetX::PTY::IO.new
    pty_io.private_init(input, output, pid, codec)
    pty_io.set_debug(true) if opts['debug']
    pty_io.set_raw if opts['raw']
    if prompt == :default
      pty_io.detect_prompt_later
    elsif prompt
      pty_io.set_expected_prompt(prompt)
    end
    pty_io
  end

  # Ensure the function is not called in an `apply()` block
  def fail_if_not_in_plan
    return if Puppet[:tasks]

    raise Puppet::ParseErrorWithIssue
      .from_issue_and_stack(Bolt::PAL::Issues::PLAN_OPERATION_NOT_SUPPORTED_WHEN_COMPILING, action: 'pty::spawn')
  end
end
