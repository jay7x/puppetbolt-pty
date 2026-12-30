# frozen_string_literal: true

# The PTY::IO data type represents an IO-object to communicate via the PTY.
# An instance of PTY::IO class is created by the `pty::spawn()` function. In a
# block form this object is passed to the block as its first parameter. In a
# non-block form it is returned by the function. This data type is not expected
# to be created manually.
#
# @method exit_code
#   Check if the process is alive. Returns Undef if it is, or its exit code
#   otherwise (128 + signal number if it was killed by a signal).
# @method close
#   Close streams and terminate the process spawned, with SIGKILL if SIGTERM is
#   not enough. Returns the exit code as `exit_code()` does.
# @method write(msg)
#   Send a message as-is, converted to the device encoding (see `pty::spawn()`).
#   Sending fails with a `pty/encoding-error` if that encoding can't represent
#   the message. Received bytes which are invalid in it are replaced by U+FFFD,
#   as is a multibyte character stalled for more than a second.
# @method send_line(msg)
#   Send a message with terminating line feed appended.
# @method read(opts)
#   Read the input if any. Returns an empty string if there is none, including
#   after the process has exited.
# @method set_prompt(prompt)
#   Set the prompt to implicitly expect by `run()` and `poll()` methods.
#   A String is treated as a regular expression, so escape special characters.
#   With `default` the prompt is detected right away by sending Enter, so log in
#   first. Returns the prompt as a Regexp.
# @method expect(pattern, opts)
#   Wait for a pattern to appear and return the text received, or Undef if it
#   doesn't within `timeout` (10 seconds by default). Fails if the process exits
#   first. A String pattern is treated as a regular expression.
# @method run(msg, opts)
#   Send a message, wait for the prompt and return the text received. The prompt
#   is deleted from its end unless `keep_prompt` is true. Returns Undef if there
#   is no prompt within `timeout` (10 seconds by default). The next call then
#   waits for that late prompt and discards the output before it, and returns
#   Undef without sending anything if it doesn't come. `set_prompt()` cancels
#   the wait. Fails if the process exits first, or if a prompt to be detected
#   isn't.
# @method poll(msg, opts)
#   Repeat `run()` until the block returns a truthy value, and return it. The
#   block gets the text received (Undef on timeout) and, optionally, the number
#   of attempts left after this one, so 0 means the last one. Returns Undef if
#   all of them fail. Options are `limit` (30 attempts by default), `interval`
#   between them (10 seconds by default), and `timeout` and `keep_prompt` of
#   every `run()`. Fails if the process exits.
# @method type_line(msg, opts)
#   Send a message by typing a char and waiting for it to be echoed back by
#   console before typing a next one. Fails if the process exits while typing.
#   The `timeout` option is how long to wait for each echo (30 seconds by
#   default), Undef is returned if it expires.
# @method set_expected_prompt(prompt)
#   Deprecated, use `set_prompt()`.
# @method pwp(msg, opts)
#   Deprecated, use `run()`.
# @method pwp_until(msg, pattern, opts)
#   Deprecated, use `poll()`. Repeats the command until the pattern is found,
#   once by default.
# @method puts(msg)
#   Deprecated, use `send_line()`.
# @method type_in(msg, opts)
#   Deprecated, use `type_line()`.
# @method check
#   Deprecated, use `exit_code()`.
# @method set_raw
#   Switch the pty to raw mode.
# @method set_cooked
#   Switch the pty to 'cooked' mode (default mode usually).
# @method set_echo(echo)
#   Enable/disable echo on the pty.
# @method set_debug(debug)
#   Enable/disable debug messages on stderr.
#
Puppet::DataTypes.create_type(:'PTY::IO') do
  interface <<-PUPPET
    attributes => {},
    functions => {
      exit_code => Callable[[], Variant[Integer, Undef]],
      check => Callable[[], Variant[Integer, Undef]],
      close => Callable[[], Integer],
      write => Callable[[String[1]], Integer],
      send_line => Callable[[String], Undef],
      puts => Callable[[String], Undef],
      read => Callable[[
        Struct[{
          maxlen => Optional[Integer[1]],
          timeout => Optional[Variant[Integer[0], Float[0.0]]]
        }],
        0, 1], String
      ],
      set_prompt => Callable[[Variant[Regexp, String, Default]], Regexp],
      set_expected_prompt => Callable[[Variant[Regexp, String, Default]], Regexp],
      expect => Callable[[
        Variant[Regexp, String[1]],
        Struct[{
          timeout => Optional[Variant[Integer[0], Float[0.0]]]
        }],
        1, 2], Variant[String, Undef]
      ],
      run => Callable[[
        String[1],
        Struct[{
          timeout => Optional[Variant[Integer[0], Float[0.0]]],
          keep_prompt => Optional[Boolean],
        }],
        1, 2], Variant[String, Undef]
      ],
      pwp => Callable[[
        String[1],
        Struct[{
          timeout => Optional[Variant[Integer[0], Float[0.0]]],
          keep_prompt => Optional[Boolean],
        }],
        1, 2], Variant[String, Undef]
      ],
      poll => Callable[[
        String[1],
        Struct[{
          interval => Optional[Variant[Integer[0], Float[0.0]]],
          limit => Optional[Integer[1]],
          timeout => Optional[Variant[Integer[0], Float[0.0]]],
          keep_prompt => Optional[Boolean]
        }],
        1, 2, Variant[Callable[1, 1], Callable[2, 2]]], Any
      ],
      pwp_until => Callable[[
        String[1],
        Variant[Regexp, String[1]],
        Struct[{
          interval => Optional[Variant[Integer[0], Float[0.0]]],
          limit => Optional[Integer[0]],
          timeout => Optional[Variant[Integer[0], Float[0.0]]],
          keep_prompt => Optional[Boolean]
        }],
        2, 3], Variant[String, Undef]
      ],
      type_line => Callable[[
        String[1],
        Struct[{
          timeout => Optional[Variant[Integer[0], Float[0.0]]]
        }],
        1, 2], Variant[String, Undef]
      ],
      type_in => Callable[[
        String[1],
        Struct[{
          timeout => Optional[Variant[Integer[0], Float[0.0]]]
        }],
        1, 2], Variant[String, Undef]
      ],
      set_raw => Callable[[], Undef],
      set_cooked => Callable[[], Undef],
      set_echo => Callable[[Boolean], Boolean],
      set_debug => Callable[[Boolean], Boolean],
    }
  PUPPET

  load_file('puppet_x/pty/io')

  PuppetX::PTY::IO.include(Puppet::Pops::Types::PuppetObject)
  implementation_class PuppetX::PTY::IO
end
