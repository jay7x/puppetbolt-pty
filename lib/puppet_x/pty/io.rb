# frozen_string_literal: true

require 'io/console'
require 'io/wait'
require 'pty'
require_relative 'codec'

# Defined PuppetX namespace
module PuppetX
  # Defined PuppetX::PTY namespace
  module PTY
    # Wrapper class for the pty interaction
    # @method write Write a string as is
    # @method send_line Write a string with line feed appended
    class IO
      def initialize
        @input = nil
        @output = nil
        @pid = nil
        @status = nil
        @prompt = nil
        @detect_prompt = false # Detect the prompt on the next run()
        @debug = false
        @buffer = new_text # Received, but not yet returned to the caller
        @codec = nil
        @received_at = 0
        @stale_prompts = 0 # Prompts still to come from timed out run() calls
        @seen = new_text # Consumed text which may hold a part of such a prompt
      end

      # Set the input, output and pid parameters. Used by `pty::spawn` function.
      # @api private
      def private_init(input, output, pid, codec = Codec.new)
        @codec = codec
        @input = input
        @output = output
        @pid = pid

        self
      end

      # Enable/disable debug messages on stderr
      # @param debug Enable debug messages if true, disable otherwise
      def set_debug(debug) # rubocop:disable Naming/AccessorMethodName
        @debug = debug
      end

      # Set the prompt to implicitly expect by `run()` and `poll()` methods
      # @param prompt The prompt to expect (as a Regexp, or a String treated as
      #   one), or `default` to detect it now, which sends Enter
      # @return The prompt as a Regexp object
      # @raise Bolt::Error (`pty/prompt-not-detected`) if it isn't detected in 10 seconds
      # @raise Bolt::Error (`pty/child-exited`) if the process exits while detecting it
      def set_prompt(prompt) # rubocop:disable Naming/AccessorMethodName
        @stale_prompts = 0
        @seen = new_text
        return detect_prompt if prompt == :default

        @detect_prompt = false
        @prompt = Regexp.new(prompt)
      end

      # Detect the prompt on the next `run()`. Used by `pty::spawn` function, as
      # the command may still be starting or logging in.
      # @api private
      def detect_prompt_later
        @detect_prompt = true
      end

      # Switch the pty to raw mode
      def set_raw
        @input.raw!
        @output.raw!
        nil
      end

      # Switch the pty to 'cooked' mode (default mode usually)
      def set_cooked
        @input.cooked!
        @output.cooked!
        nil
      end

      # Enable/disable echo on the pty
      # @param echo Enable echo if true, disable otherwise
      def set_echo(echo) # rubocop:disable Naming/AccessorMethodName
        @input.echo = echo
        @output.echo = echo
      end

      # Read the input if any
      # @param opts Option hash
      # @option opts timeout How long to collect the input, in total
      # @option opts maxlen How many bytes to read at once
      # @return The text read. It's an empty string if there is no input, including
      #   after the process has exited.
      def read(opts = {})
        deadline = deadline_in(opts['timeout'] || 2)
        maxlen = opts['maxlen'] || 4096
        raise ArgumentError, 'maxlen must be positive' unless maxlen.positive?

        begin
          loop { break unless fill(deadline, maxlen) && now < deadline }
        rescue Errno::EIO, EOFError
          # The process has exited. Keep what was read so far.
        end
        text = consume(@buffer.length)
        debug_msg '<|', text
        text
      end

      # Send a message as-is
      # @param msg Message to send
      # @return Amount of bytes sent
      def write(msg)
        @output.write(@codec.encode(msg))
      end

      # Send a message with terminating line feed appended
      # @param msg Message to send
      # @return Undef
      def send_line(msg)
        debug_msg '|>', msg
        @output.puts(@codec.encode(msg))
      end

      # Wait for a pattern to appear (or until timeout expires)
      # @param pattern Pattern to look for (as a Regexp, or a String treated as one)
      # @param opts Options hash
      # @option opts timeout How long to look for the pattern, in total
      # @return The text received on success
      # @return Undef if no prompt was found
      # @raise Bolt::Error (`pty/child-exited`) if the process exits before the pattern appears
      def expect(pattern, opts = {})
        match = expect_before(Regexp.new(pattern), deadline_in(opts['timeout'] || 10))
        match && (match.pre_match + match[0])
      end

      # Send a message, wait for the prompt and return the text received
      # @param msg Message to send
      # @param opts Options hash
      # @option opts timeout How long to look for the prompt (see `expect()` method)
      # @option opts keep_prompt Do not delete prompt from the end of the text received
      # @return The text received on success
      # @return Undef if no prompt was found. The next call then waits for that
      #   late prompt and discards the output before it, and returns Undef
      #   without sending anything if it doesn't come.
      #   `set_prompt()` cancels the wait.
      # @raise Bolt::Error (`pty/child-exited`) if the process exits before the prompt appears
      # @raise Bolt::Error (`pty/prompt-not-detected`) if the prompt is to be
      #   detected and it isn't in 10 seconds, which `timeout` doesn't limit
      def run(msg, opts = {})
        raise 'Set prompt to expect with set_prompt() before calling run()' unless @prompt || @detect_prompt

        detect_prompt if @detect_prompt
        keep_prompt = opts['keep_prompt'] || false
        deadline = deadline_in(opts['timeout'] || 10)
        return nil unless skip_stale_prompts(deadline)

        fail_on_child_exit(@prompt.inspect) { send_line(msg) }
        match = expect_before(@prompt, deadline)
        unless match
          @stale_prompts += 1
          return nil
        end
        keep_prompt ? match.pre_match + match[0] : match.pre_match
      end

      # Repeat `run()` until the block returns a truthy value
      # @param msg Message to send
      # @param opts Options hash
      # @option opts limit How many attempts to make, 30 by default
      # @option opts interval Time to sleep between attempts, 10 seconds by default
      # @option opts timeout How long to look for the prompt on every attempt (see `expect()` method)
      # @option opts keep_prompt Do not delete prompt from the end of the text received
      # @yieldparam out The text received, or Undef if no prompt was found
      # @yieldparam left How many attempts are left after this one
      # @return The first truthy value returned by the block
      # @return Undef if the block never returned one
      # @raise Bolt::Error (`pty/child-exited`) if the process exits while waiting for the prompt
      def poll(msg, opts = {})
        raise ArgumentError, 'poll() requires a block' unless block_given?

        interval = opts['interval'] || 10
        ((opts['limit'] || 30) - 1).downto(0) do |left|
          debug_msg '..', "poll() #{left} attempt(s) left after this one"
          result = yield(run(msg, opts), left)
          return result if result

          pause(interval) if left.positive?
        end
        nil
      end

      # Send a message by typing a char and waiting for it to be echoed back by
      # console before typing a next one
      # @param msg Message to type-in on the pty
      # @param opts Options hash
      # @option opts timeout How long to wait for each typed char to be echoed
      #   back, 30 seconds by default. It doesn't limit the total typing time.
      # @return Original message on success
      # @return Undef if a typed char wasn't echoed back in time
      # @raise Bolt::Error (`pty/child-exited`) if the process exits while typing
      def type_line(msg, opts = {})
        timeout = opts['timeout'] || 30
        chars = msg.chars
        encoded = chars.map { |c| @codec.encode(c) } # Fail before anything is typed
        read # Flush input
        fail_on_child_exit('typed input to be echoed') do
          chars.zip(encoded).each do |c, bytes|
            @output.write bytes
            deadline = deadline_in(timeout)
            loop do
              char = next_char(deadline)
              break if char == c
              # Check the clock too, as other output may never stop
              return nil unless char && now < deadline
            end
          end
          # The kernel echoes input even after the child exit, make sure it's alive
          deadline = deadline_in(1)
          nil while fill(deadline_in(0)) && now < deadline
          debug_msg '|>', msg
          @output.putc "\n"
        end
        msg
      end

      # Check the process status
      # @return Undef if process is alive
      # @return Exit code if exited, or 128 + signal number if killed by a signal
      def exit_code
        unless @status
          status = ::PTY.check(@pid, false)
          @status = status unless status&.stopped? # A stopped process is still alive
        end
        @status && status_code(@status)
      end

      # Close the streams and terminate the process spawned. It gets SIGKILL if
      # it's still running 5 seconds after SIGTERM.
      # @return Exit code, or 128 + signal number if killed by a signal
      def close
        @input.close
        @output.close
        @status ||= terminate # Don't signal a reaped process, its PID may be reused already
        status_code(@status)
      end

      # @deprecated Use `set_prompt()`
      def set_expected_prompt(prompt) # rubocop:disable Naming/AccessorMethodName
        deprecated('set_expected_prompt', 'set_prompt')
        set_prompt(prompt)
      end

      # @deprecated Use `run()`
      def pwp(msg, opts = {})
        deprecated('pwp', 'run')
        run(msg, opts)
      end

      # Repeat `run()` until the pattern is found, once by default
      # @deprecated Use `poll()`
      # @return The text received on success
      # @return Undef if no prompt nor pattern was found
      def pwp_until(msg, pattern, opts = {})
        deprecated('pwp_until', 'poll')
        # `limit => 0` sends nothing
        defaults = { 'limit' => opts['limit'] || 1, 'interval' => opts['interval'] || 10 }
        poll(msg, opts.merge(defaults)) { |out, _left| out if out&.match?(pattern) }
      end

      # @deprecated Use `send_line()`
      def puts(msg)
        deprecated('puts', 'send_line')
        send_line(msg)
      end

      # @deprecated Use `type_line()`
      def type_in(msg, opts = {})
        deprecated('type_in', 'type_line')
        type_line(msg, opts)
      end

      # @deprecated Use `exit_code()`
      def check
        deprecated('check', 'exit_code')
        exit_code
      end

      private

      def deprecated(name, replacement)
        require 'bolt/logger' # Loaded here to keep the data type usable without Bolt
        Bolt::Logger.deprecate_once("pty_#{name}", "PTY::IO #{name}() is deprecated, use #{replacement}() instead")
      end

      # How long close() waits after SIGTERM before sending SIGKILL, in seconds.
      # Not a constant, as Bolt may load this file twice.
      def kill_timeout
        5
      end

      def status_code(status)
        status.exited? ? status.exitstatus : 128 + status.termsig
      end

      # Stop the process and reap it
      # @return Process::Status
      def terminate
        Process.kill('TERM', @pid)
        status = reap(grace) || off_fiber { reap(kill_timeout - grace) }
        return status if status

        Process.kill('KILL', @pid)
        Process.wait2(@pid).last
      end

      # Wait for the process to exit
      # @return Process::Status, or nil if it's still running after that time
      def reap(seconds)
        deadline = deadline_in(seconds)
        loop do
          (_, status) = Process.wait2(@pid, Process::WNOHANG)
          return status if status || now >= deadline

          sleep 0.01
        end
      end

      def now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      def deadline_in(seconds)
        now + seconds
      end

      def new_text
        String.new(encoding: Encoding::UTF_8)
      end

      # The Bolt executor, if other plan fibers can run while this one waits
      def parallel_executor
        return unless defined?(Puppet)

        executor = Puppet.lookup(:bolt_executor) { nil }
        executor if executor.respond_to?(:run_in_thread) && executor.in_parallel?
      end

      # Run a blocking wait in a thread inside `parallelize`, so that other fibers
      # proceed. The block must not touch the state of this object.
      def off_fiber
        executor = parallel_executor
        return yield unless executor

        ok, value = executor.run_in_thread do
          [true, yield]
        rescue StandardError => e
          [false, e]
        end
        raise value unless ok

        value
      end

      # How long to block all fibers before giving up this one, in seconds. Bolt
      # may take 0.5s to resume a fiber, so quick replies are awaited in place.
      def grace
        0.1
      end

      def wait_for_input(seconds)
        return @input.wait_readable(seconds) if seconds <= grace

        @input.wait_readable(grace) || off_fiber { @input.wait_readable(seconds - grace) }
      end

      def pause(seconds)
        off_fiber { sleep seconds }
      end

      # How long to wait for the rest of a character before giving it up, in seconds
      def stall_timeout
        1
      end

      # How long to look for the prompt to detect, in seconds
      def detect_timeout
        10
      end

      # How long the output has to be silent to be considered complete, in seconds
      def quiet_time
        1
      end

      # Send Enter until two replies in a row end with the same line, and expect
      # that line as the prompt from now on
      def detect_prompt
        deadline = deadline_in(detect_timeout)
        line = fail_on_child_exit('the prompt to be detected') { repeated_line(deadline) }
        unless line
          require 'bolt/error' # Loaded here to keep the data type usable without Bolt
          raise Bolt::Error.new("No prompt detected in #{detect_timeout} seconds", 'pty/prompt-not-detected')
        end

        # The line break before the prompt is not a part of the output
        @prompt = Regexp.new("(?:\\R|^)#{Regexp.escape(line)}")
        @detect_prompt = false
        debug_msg '..', "Detected prompt: #{@prompt.inspect}"
        @prompt
      end

      # @return The line, or nil on timeout
      def repeated_line(deadline)
        previous = nil
        read_until_quiet(deadline) # Let the pending output end first
        while now < deadline
          send_line('')
          break unless fill(deadline) # No reply at all

          line = read_until_quiet(deadline).split(%r{[\r\n]}, -1).last.to_s
          return line if line == previous && !line.strip.empty?

          previous = line
        end
        nil
      end

      def read_until_quiet(deadline)
        nil while fill([deadline, now + quiet_time].min) && now < deadline
        text = consume(@buffer.length)
        debug_msg '<|', text
        text
      end

      # Wait for input until the deadline and add it to the buffer
      # @return false if nothing came
      def fill(deadline, maxlen = 4096)
        loop do
          stalls_at = @received_at + stall_timeout if @codec.pending?
          return receive(maxlen) if wait_for_input([[deadline, stalls_at].compact.min - now, 0].max)
          return true if stalls_at && now >= stalls_at && flush_codec
          return false if now >= deadline
        end
      end

      def receive(maxlen)
        @buffer << @codec.decode(@input.read_nonblock(maxlen))
        @received_at = now
        true
      rescue Errno::EIO, EOFError
        flush_codec
        raise
      end

      # @return true if it added something to the buffer
      def flush_codec
        text = @codec.flush
        @buffer << text
        !text.empty?
      end

      # Take the text off the buffer, noting any late prompts in it
      def consume(length)
        text = @buffer.slice!(0, length)
        note_late_prompts(text) if @stale_prompts.positive?
        text
      end

      # Count off the late prompts, which may be split between consumed pieces
      def note_late_prompts(text)
        @seen << text
        while @stale_prompts.positive? && (match = @prompt.match(@seen))
          @seen = match.post_match
          @stale_prompts -= 1
        end
        @seen = new_text if @stale_prompts.zero?
        @seen = @seen[-4096..] if @seen.length > 4096
      end

      # Fill the buffer until the block returns something or the deadline passes
      def await(deadline)
        loop do
          found = yield
          return found if found
          # Check the clock too, as the input may never stop
          return yield unless fill(deadline) && now < deadline
        end
      end

      # Wait for the pattern and take the text up to the end of it off the buffer
      # @return MatchData, or nil on timeout
      def expect_before(regexp, deadline)
        fail_on_child_exit(regexp.inspect) do
          match = await(deadline) { regexp.match(@buffer) }
          debug_msg '<|', consume(match.end(0)) if match
          match
        end
      end

      def skip_stale_prompts(deadline)
        fail_on_child_exit(@prompt.inspect) do
          while @stale_prompts.positive?
            # The first part of the prompt may have been consumed already
            match = await(deadline) { @prompt.match(@seen + @buffer) }
            return false unless match

            debug_msg '<|', consume([match.end(0) - @seen.length, 0].max)
          end
        end
        true
      end

      def next_char(deadline)
        loop do
          return consume(1) unless @buffer.empty?
          return nil unless fill(deadline)
        end
      end

      # Turn the OS error caused by the process exit into a readable one
      # @param waiting_for What was awaited, for the error message
      def fail_on_child_exit(waiting_for)
        yield
      rescue Errno::EIO, EOFError
        require 'bolt/error' # Loaded here to keep the data type usable without Bolt
        raise Bolt::Error.new("PTY child process exited while waiting for #{waiting_for}", 'pty/child-exited')
      end

      # Print debug message of a kind on stderr
      # @param kind Message kind (anything actually, but mostly reflex was it received or sent)
      # @param msg Message to print
      def debug_msg(kind, msg)
        $stderr.write kind, ' ', msg.to_s.dup.force_encoding(Encoding::UTF_8).scrub.tr("\e\n\r ", '␛↴↵␣'), "\n" if @debug
      end
    end
  end
end
