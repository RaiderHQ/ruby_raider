# frozen_string_literal: true

# The operating system's scheduler and notifications, pretended: `fake_system_program.rb COMMAND ARGS...`.
# Each command is written to $FAKE_SYSTEM/calls.jsonl with its input, and answered from state.json.
# $FAKE_FAIL names what fails (bootstrap, /Create, enable, crontab-save, notify ...).
require 'json'

# Paths and crontabs are UTF-8 whatever language the test runs under
Encoding.default_external = Encoding::UTF_8

dir = ENV.fetch('FAKE_SYSTEM')
state_file = File.join(dir, 'state.json')
state = File.exist?(state_file) ? JSON.parse(File.read(state_file)) : { 'on' => {}, 'crontab' => nil }
on = state['on']
command = File.basename(ARGV.first)
args = ARGV.drop(1)
record = { 'argv' => ARGV.dup }
fails = ->(what) { ENV['FAKE_FAIL'].to_s.split(',').include?(what) }
answer = lambda do |status, out = '', err = ''|
  File.write(state_file, JSON.generate(state))
  File.open(File.join(dir, 'calls.jsonl'), 'a') { |file| file.puts(JSON.generate(record)) }
  $stdout.write(out)
  $stderr.write(err)
  exit(status)
end

case command
when 'plutil'
  answer.call(1, '', 'bad plist') if fails.call('plutil')
when 'launchctl'
  verb = args.first
  answer.call(5, '', "#{verb} refused") if fails.call(verb)
  case verb
  when 'bootstrap'
    on[File.basename(args.last, '.plist')] = true
    # Something gets in the way of the file Raider writes next
    Dir.mkdir(ENV['FAKE_BLOCK']) if ENV['FAKE_BLOCK']
  when 'bootout' then answer.call(3, '', 'no such service') unless on.delete(args.last.split('/').last)
  when 'print' then answer.call(113) unless on[args.last.split('/').last]
  end
when 'schtasks.exe'
  verb = args.first
  answer.call(1, '', "ERROR: #{verb} refused") if fails.call(verb)
  case verb
  when '/Create'
    record['xml'] = File.binread(args[args.index('/XML') + 1]).force_encoding(Encoding::UTF_16LE).encode(Encoding::UTF_8)
    on[args[2]] = true
  when '/Delete' then answer.call(1, '', 'ERROR: The system cannot find the file specified.') unless on.delete(args[2])
  when '/Query' then answer.call(0, on.keys.map { |name| %("#{name}","N/A","Ready"\r\n) }.join)
  end
when 'systemctl'
  verb = args[1]
  answer.call(1, '', "Failed to #{verb}") if fails.call(verb)
  case verb
  when 'enable' then on[args.last] = true
  when 'disable' then on.delete(args.last)
  when 'is-enabled' then answer.call(1) unless on[args.last]
  end
when 'crontab'
  if args.first == '-l'
    answer.call(1, '', 'crontab: permission denied') if fails.call('crontab-read')
    answer.call(state['crontab'] ? 0 : 1, state['crontab'].to_s, state['crontab'] ? '' : 'no crontab for someone')
  end
  record['stdin'] = $stdin.read
  answer.call(1, '', 'crontab: errors in crontab file') if fails.call('crontab-save')
  state['crontab'] = record['stdin']
when 'osascript', 'notify-send', 'powershell.exe'
  record['env'] = ENV.to_h.slice('RAIDER_NOTIFY_TITLE', 'RAIDER_NOTIFY_MESSAGE')
  answer.call(1, '', 'no desktop here') if fails.call('notify')
else
  answer.call(127, '', "the fake system knows no #{command}")
end
answer.call(0)
