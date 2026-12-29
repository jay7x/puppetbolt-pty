# frozen_string_literal: true

# Defined PuppetX namespace
module PuppetX
  # Defined PuppetX::PTY namespace
  module PTY
    # Converts between the device encoding and UTF-8
    class Codec
      def initialize(name = nil)
        @encoding = Encoding.find(name || 'UTF-8')
        raise ArgumentError, "Encoding #{name} is not ASCII compatible" unless @encoding.ascii_compatible?

        reset
      end

      # @return The UTF-8 text of the complete characters received so far
      def decode(bytes)
        if @converter
          @pending = true
          return @converter.convert(bytes)
        end

        @partial << bytes
        take(@partial.bytesize - incomplete_bytes(@partial))
      end

      # @return true if an unfinished character may be held back
      def pending?
        @converter ? @pending : !@partial.empty?
      end

      # Give up waiting for the rest of an unfinished character
      # @return The replacement for it, or an empty string if there is none
      def flush
        return take(@partial.bytesize) unless @converter

        text = @converter.finish
        reset
        text
      end

      # @return The bytes to send to the device
      # @raise Bolt::Error (`pty/encoding-error`) if the device encoding can't represent the text
      def encode(text)
        return text unless @converter

        text.encode(@encoding).b
      rescue EncodingError
        require 'bolt/error' # Loaded here to keep the data type usable without Bolt
        # The text is left out of the message, it may be a secret
        raise Bolt::Error.new("Cannot represent the message in #{@encoding.name}", 'pty/encoding-error')
      end

      private

      def reset
        @partial = ''.b # Bytes of a not yet complete UTF-8 character
        @pending = false
        # UTF-8 needs no converter, and Ruby has none from UTF-8 to itself
        return if @encoding == Encoding::UTF_8

        @converter = Encoding::Converter.new(@encoding, Encoding::UTF_8, invalid: :replace, undef: :replace)
      end

      # Take bytes off the partial ones, replacing the invalid ones
      def take(size)
        text = @partial.byteslice(0, size).force_encoding(Encoding::UTF_8).scrub
        @partial = @partial.byteslice(size, @partial.bytesize - size)
        text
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
    end
  end
end
