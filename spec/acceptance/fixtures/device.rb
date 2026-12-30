# frozen_string_literal: true

# A program to talk to over a PTY, behaving in the ways real devices do

# It's not a spec, so writing to stdout is its job
# rubocop:disable RSpec/Output

require 'io/console'

$stdout.sync = true

def stamp
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

# A question, then a password prompt which drops anything typed before it
def login
  print 'Continue (yes/no)? '
  exit 1 unless $stdin.gets&.chomp == 'yes'

  password = $stdin.noecho do
    $stdin.iflush
    print 'Password: '
    $stdin.gets&.chomp
  end
  puts
  return if password == 's3cret'

  puts 'Permission denied'
  exit 1
end

# Waits for a single key, which has no line feed after it
def pager
  puts 'line 1', 'line 2'
  $stdin.raw do
    print '--More--'
    $stdin.getc
  end
  print "\r        \r"
  puts 'line 3'
end

def console(prompt)
  queries = 0
  loop do
    print prompt
    line = $stdin.gets
    break unless line

    command, arg = line.b.chomp.split(' ', 2) # Any encoding may come
    case command
    when nil then next
    when 'echo' then puts arg
    when 'pid' then puts "pid=#{Process.pid}"
    when 'hex' then puts "hex=#{arg.to_s.b.unpack1('H*')}"
    when 'latin1' then $stdout.write("f\xFCr\n".b)
    when 'pager' then pager
    when 'job' then puts 'Commit JID = JID_42'
    when 'status' then puts "Status=#{((queries += 1) < 3) ? 'Running' : 'Completed'}"
    when 'stamp'
      puts "start=#{stamp}"
      sleep Float(arg)
      puts "end=#{stamp}"
    when 'reboot'
      puts 'Rebooting...'
      exit 3
    else puts "ERROR: unknown command #{command}"
    end
  end
end

case ARGV.shift
when 'console' then console('dev> ')
when 'color' then console("\e[1;32mdev\e[0m> ")
when 'login'
  login
  console('dev> ')
when 'args' then puts ARGV.inspect
when 'env' then ARGV.each { |name| puts "#{name}=#{ENV.fetch(name, '(unset)')}" }
end

# rubocop:enable RSpec/Output
