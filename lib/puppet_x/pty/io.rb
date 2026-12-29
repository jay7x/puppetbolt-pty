# frozen_string_literal: true

require 'io/console'
require 'io/wait'
require 'pty'

# Defined PuppetX namespace
module PuppetX
  # Defined PuppetX::PTY namespace
  module PTY
    # Wrapper class for the pty interaction
    # @method write Write a string as is
    # @method puts Write a string with line feed appended
    class IO
      def initialize
        @input = nil
        @output = nil
        @pid = nil
        @status = nil
        @prompt = nil
        @debug = false
        @buffer = new_text # Received, but not yet returned to the caller
        @partial = ''.b # Bytes of a not yet complete UTF-8 character
        @stale_prompts = 0 # Prompts still to come from timed out pwp() calls
        @seen = new_text # Consumed text which may hold a part of such a prompt
      end

      # Set the input, output and pid parameters. Used by `pty::spawn` function.
      # @api private
      def private_init(input, output, pid)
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

      # Set the prompt to implicitly expect by `pwp()` and `pwp_until()` methods
      # @param prompt The prompt to expect (as a Regexp, or a String treated as one)
      # @return The prompt as a Regexp object
      def set_expected_prompt(prompt) # rubocop:disable Naming/AccessorMethodName
        @stale_prompts = 0
        @seen = new_text
        @prompt = Regexp.new(prompt)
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
        @output.write(msg)
      end

      # Send a message with terminating line feed appended
      # @param msg Message to send
      # @return Undef
      def puts(msg)
        debug_msg '|>', msg
        @output.puts(msg)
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
      #   `set_expected_prompt()` cancels the wait.
      # @raise Bolt::Error (`pty/child-exited`) if the process exits before the prompt appears
      def pwp(msg, opts = {})
        raise 'Set prompt to expect with set_expected_prompt() before calling pwp()' unless @prompt

        keep_prompt = opts['keep_prompt'] || false
        deadline = deadline_in(opts['timeout'] || 10)
        return nil unless skip_stale_prompts(deadline)

        fail_on_child_exit(@prompt.inspect) { puts(msg) }
        match = expect_before(@prompt, deadline)
        unless match
          @stale_prompts += 1
          return nil
        end
        keep_prompt ? match.pre_match + match[0] : match.pre_match
      end

      # Send the message, wait for the prompt, check for the pattern, repeat if not found
      # @param msg Message to send
      # @param pattern Pattern to look for in the output
      # @param opts Options hash
      # @option opts limit How many iterations to do
      # @option opts interval Time to sleep between iterations
      # @option opts timeout How long to look for the prompt on every iteration (see `expect()` method)
      # @option opts keep_prompt Do not delete prompt from the end of the text received
      # @return The text received on success
      # @return Undef if no prompt nor pattern was found
      # @raise Bolt::Error (`pty/child-exited`) if the process exits while waiting for the prompt
      def pwp_until(msg, pattern, opts = {})
        limit = opts['limit'] || 1
        interval = opts['interval'] || 10
        limit.downto(1) do |left|
          debug_msg '..', "pwp_until() ##{left} attempt(s) left"
          out = pwp(msg, opts)
          return out if out&.match? pattern

          pause(interval) if left > 1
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
      def type_in(msg, opts = {})
        timeout = opts['timeout'] || 30
        read # Flush input
        fail_on_child_exit('typed input to be echoed') do
          msg.chars.each do |c|
            @output.putc c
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
      def check
        unless @status
          status = ::PTY.check(@pid, false)
          @status = status unless status&.stopped? # A stopped process is still alive
        end
        @status && exit_code(@status)
      end

      # Close the streams and terminate the process spawned. It gets SIGKILL if
      # it's still running 5 seconds after SIGTERM.
      # @return Exit code, or 128 + signal number if killed by a signal
      def close
        @input.close
        @output.close
        @status ||= terminate # Don't signal a reaped process, its PID may be reused already
        exit_code(@status)
      end

      private

      # How long close() waits after SIGTERM before sending SIGKILL, in seconds.
      # Not a constant, as Bolt may load this file twice.
      def kill_timeout
        5
      end

      def exit_code(status)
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

      # Wait for input until the deadline and add it to the buffer
      # @return false if nothing came
      def fill(deadline, maxlen = 4096)
        return false unless wait_for_input([deadline - now, 0].max)

        @partial << @input.read_nonblock(maxlen)
        decode(@partial.bytesize - incomplete_bytes(@partial))
        true
      rescue Errno::EIO, EOFError
        decode(@partial.bytesize)
        raise
      end

      # Move bytes to the text buffer, replacing the invalid ones
      def decode(size)
        @buffer << @partial.byteslice(0, size).force_encoding(Encoding::UTF_8).scrub
        @partial = @partial.byteslice(size, @partial.bytesize - size)
      end

      # Count the bytes of an unfinished UTF-8 character at the end
      def incomplete_bytes(bytes)
        tail = bytes.bytes.last(3)
        lead = tail.rindex { |b| b.between?(0xC2, 0xF4) }
        return 0 unless lead && tail.drop(lead + 1).all? { |b| b.between?(0x80, 0xBF) }

        length = tail.size - lead
        needed = [0xC0, 0xE0, 0xF0].count { |min| tail[lead] >= min } + 1
        (length < needed) ? length : 0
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
        $stderr.write kind, ' ', msg.to_s.tr("\e\n\r ", '␛↴↵␣'), "\n" if @debug
      end
    end
  end
end
