# frozen_string_literal: true

require 'digest'
require 'time'
require_relative '../../support/schedule_sandbox'

# `raider schedule` as the real command, with the real files, locks, logs and reports. Only the operating
# system's scheduler and notifications are stand-ins (spec/support/fake_scheduler_system.rb), and HOME is
# a temporary folder.
# One command leaves files, output, an exit code and calls to the system, checked together
# rubocop:disable RSpec/MultipleExpectations
RSpec.describe 'raider schedule' do
  let(:sandbox) { ScheduleSandbox.new.bare_project }
  let(:root) { sandbox.project }
  let(:os_id) { "dev.rubyraider.schedule.#{Digest::SHA256.hexdigest(root)[0, 10]}.nightly" }

  after { sandbox.remove }

  def raider(*args, **) = sandbox.schedule(*args, **)

  def add(name = 'nightly', *args, **)
    args = %w[--every day --at 08:00] if args.empty?
    raider('add', name, *args, **)
  end

  def listed(**) = JSON.parse(raider('list', '--json', **).out)

  def state_of(name = 'nightly', **) = listed(**)['schedules'].find { |row| row['name'] == name }['os_state']

  def argv_of(calls) = calls.map { |call| call['argv'] }

  # Every kind of schedule, as `add` takes it and as it is worded
  rules = { 'hour' => [%w[--every hour --at :20], 'every hour at :20'],
            'day' => [%w[--every day --at 18:45], 'every day at 18:45'],
            'weekday' => [%w[--every weekday --at 18:45], 'every weekday at 18:45'],
            'week' => [%w[--every week --on sun --at 18:45], 'every week on sun at 18:45'] }

  describe 'on a Mac' do
    let(:agent_file) { File.join(sandbox.home, 'Library/LaunchAgents', "#{os_id}.plist") }
    let(:domain) { "gui/#{Process.uid}" }

    it 'writes the LaunchAgent, tells launchd to load it and saves the schedule' do
      added = add('nightly', '--every', 'week', '--on', 'mon', '--at', '07:30')

      expect([added.code, added.err]).to eq([0, ''])
      expect(added.out).to match(/\AScheduled nightly: every week on mon at 07:30, next run Mon 07:30\n\z/)
      expect(argv_of(sandbox.calls).map { |argv| argv[0..1] })
        .to eq([%w[/usr/bin/plutil -lint], %w[/bin/launchctl bootout], %w[/bin/launchctl bootstrap]])
      expect(argv_of(sandbox.calls).last).to eq(['/bin/launchctl', 'bootstrap', domain, agent_file])
      agent = sandbox.launch_agent('nightly')
      expect(agent['Label']).to eq(os_id)
      expect(agent['ProgramArguments'][1]).to eq('.raider/schedules/start.rb')
      expect(agent['ProgramArguments'].last(8)).to eq(['schedule', 'run', 'nightly', '--project', root, '--trigger', 'schedule'].unshift('raider'))
      expect(agent['WorkingDirectory']).to eq(root)
      log = sandbox.path('.raider/schedules/nightly/scheduler.log')
      expect(agent.values_at('StandardOutPath', 'StandardErrorPath')).to eq([log, log])
      expect(agent['StartCalendarInterval']).to eq('Weekday' => 1, 'Hour' => 7, 'Minute' => 30)
      expect(sandbox.entries.first).to include('name' => 'nightly', 'os_id' => os_id, 'selection' => { 'kind' => 'all' })
      expect(sandbox.read('.gitignore')).to eq(".raider/schedules/\n")
      expect(File.stat(sandbox.path('.raider/schedules')).mode & 0o777).to eq(0o700)
    end

    calendars = { 'hour' => { 'Minute' => 20 }, 'day' => { 'Hour' => 18, 'Minute' => 45 },
                  'weekday' => (1..5).map { |day| { 'Weekday' => day, 'Hour' => 18, 'Minute' => 45 } },
                  'week' => { 'Weekday' => 0, 'Hour' => 18, 'Minute' => 45 } }

    rules.each do |every, (args, description)|
      it "gives launchd exactly this LaunchAgent #{description}" do
        add('nightly', *args)
        agent = sandbox.launch_agent('nightly')
        log = sandbox.path('.raider/schedules/nightly/scheduler.log')
        bundle = agent['ProgramArguments'][2]
        path = [File.dirname(RbConfig.ruby), File.dirname(bundle), '/usr/bin', '/bin'].uniq.join(':')
        # The gem and Bundler settings of the computer that runs the tests may come besides these
        environment = agent.delete('EnvironmentVariables').reject { |key, _| key.start_with?('GEM_', 'BUNDLE_') }

        expect(environment).to eq('PATH' => path, 'LANG' => 'en_US.UTF-8')
        expect(bundle).to end_with('/bundle')
        # No other key: nothing runs it at login, for one
        expect(agent).to eq('Label' => os_id, 'WorkingDirectory' => root, 'StandardOutPath' => log, 'StandardErrorPath' => log,
                            'ProgramArguments' => [RbConfig.ruby, '.raider/schedules/start.rb', bundle, 'exec', 'raider', 'schedule', 'run',
                                                   'nightly', '--project', root, '--trigger', 'schedule'],
                            'StartCalendarInterval' => calendars.fetch(every))
      end
    end

    it 'runs a weekday schedule on the five weekdays and an hourly one every hour' do
      add('workdays', '--every', 'weekday', '--at', '09:05')
      add('hourly', '--every', 'hour', '--at', ':15')

      expect(sandbox.launch_agent('workdays')['StartCalendarInterval'].map { |day| day['Weekday'] }).to eq([1, 2, 3, 4, 5])
      expect(sandbox.launch_agent('hourly')['StartCalendarInterval']).to eq('Minute' => 15)
    end

    it 'replaces a schedule and lists what it is now' do
      sandbox.write('spec/a_spec.rb', '')
      sandbox.write('spec/b_spec.rb', '')
      add
      replaced = add('nightly', '--every', 'day', '--at', '22:00', 'spec/a_spec.rb', 'spec/b_spec.rb', '--notify', '--retries', '2', '--show-browser')
      expect(replaced.err).to include('Show the browser needs a project made with Ruby Raider 4.0 or later')
      sandbox.write('helpers/driver_helper.rb', "require 'ruby_raider/runtime'\n")
      replaced = add('nightly', '--every', 'day', '--at', '22:00', 'spec/a_spec.rb', 'spec/b_spec.rb', '--notify', '--retries', '2', '--show-browser')
      add('tagged', '--every', 'day', '--at', '06:00', '--tag', 'smoke')
      add('single', '--every', 'day', '--at', '06:00', 'spec/a_spec.rb')

      expect(replaced.out).to start_with('Replaced nightly: every day at 22:00')
      expect(sandbox.entries.map { |entry| entry['name'] }).to eq(%w[nightly single tagged])
      text = raider('list').out.lines
      expect(text[0]).to match(/\Anightly +2 files, every day at 22:00 \(notify, browser shown\)  next \w+ \d+ \w+ 22:00  never run  ok\n/)
      expect(text[1]).to match(%r{\Asingle +spec/a_spec\.rb, every day at 06:00  next })
      expect(text[2]).to match(/\Atagged +tag smoke, every day at 06:00  next /)
      expect(listed['schedules'].first).to include('retries' => 2, 'notify' => true, 'show_browser' => true, 'last' => nil, 'os_state' => 'ok',
                                                   'selection' => { 'kind' => 'files', 'files' => %w[spec/a_spec.rb spec/b_spec.rb] })
    end

    it 'removes the schedule from launchd, the disk and schedules.yml' do
      add
      sandbox.forget_calls
      removed = raider('remove', 'nightly')

      expect([removed.code, removed.out]).to eq([0, "Removed nightly\n"])
      expect(argv_of(sandbox.calls)).to eq([['/bin/launchctl', 'bootout', "#{domain}/#{os_id}"]])
      expect(sandbox.plists).to eq([])
      expect(sandbox.entries).to eq([])
      expect(raider('list').out).to eq("No schedules yet: raider schedule add <name> --every day --at 08:00\n")
      again = raider('remove', 'nightly')
      expect([again.code, again.err]).to eq([2, "No schedule nightly\n"])
    end

    it 'removes only the schedule it is asked to' do
      add
      add('weekly', '--every', 'week', '--on', 'mon', '--at', '07:00')

      raider('remove', 'nightly')

      expect(sandbox.entries.map { |entry| entry['name'] }).to eq(['weekly'])
      expect(sandbox.plists.map { |file| file[/\w+(?=\.plist\z)/] }).to eq(['weekly'])
      expect(listed['schedules'].map { |row| row.values_at('name', 'os_state') }).to eq([%w[weekly ok]])
    end

    it 'leaves nothing behind when launchd refuses to load the job' do
      refused = add(fail: 'bootstrap')

      expect(refused.code).to eq(2)
      expect(refused.err).to eq("launchd could not load #{os_id}: bootstrap refused\n")
      expect(sandbox.plists).to eq([])
      expect(File).not_to exist(sandbox.path('.raider/schedules/schedules.yml'))
    end

    it 'takes the job out of launchd again when schedules.yml can not be saved' do
      refused = add(extra: { 'FAKE_BLOCK' => sandbox.path('.raider/schedules/schedules.yml') })

      expect(refused.code).to eq(2)
      expect(refused.err).to include('the launchd entry was removed too, so nightly is not scheduled')
      expect([sandbox.system_state['on'], sandbox.plists]).to eq([{}, []])
    end

    it 'shows the next run in the future, also when today its time has passed' do
      now = Time.now
      past = [now - 120, Time.local(now.year, now.month, now.day)].max
      add('nightly', '--every', 'day', '--at', past.strftime('%H:%M'))

      expect(Time.iso8601(listed['schedules'].first['next_run_at'])).to be_between(now, now + (26 * 3600))
    end

    it 'keeps the old LaunchAgent when the new one does not pass plutil' do
      add
      before = File.read(agent_file)
      refused = add('nightly', '--every', 'day', '--at', '23:00', fail: 'plutil')

      expect(refused.code).to eq(2)
      expect(refused.err).to include('is invalid: bad plist')
      expect(File.read(agent_file)).to eq(before)
      expect(Dir.children(File.dirname(agent_file))).to eq(["#{os_id}.plist"])
    end

    it 'says what is wrong with a schedule that can no longer run' do
      sandbox.write('spec/a_spec.rb', '')
      add('nightly', '--every', 'day', '--at', '08:00', 'spec/a_spec.rb')

      FileUtils.rm(sandbox.path('spec/a_spec.rb'))
      expect(state_of).to eq('test file not found: spec/a_spec.rb')
      sandbox.write('.raider/schedules/start.rb', '')
      expect(state_of).to eq('start script missing: re-schedule')
      File.write(sandbox.path('.raider/schedules/schedules.yml'), YAML.dump('schedules' => [sandbox.entries.first.merge('ruby' => '/gone/ruby')]))
      expect(state_of).to eq('Ruby not found: re-schedule')
    end

    it 'says when launchd lost the job and when schedules.yml lost the entry' do
      add
      sandbox.system_state = { 'on' => {} }
      expect(state_of).to eq('missing from launchd')

      File.write(sandbox.path('.raider/schedules/schedules.yml'), "schedules: []\n")
      expect(listed['schedules']).to eq([{ 'name' => 'nightly', 'every' => nil, 'at' => nil, 'on' => nil, 'retries' => nil, 'notify' => nil,
                                           'show_browser' => nil, 'selection' => nil, 'next_run_at' => nil, 'os_state' => 'missing from schedules.yml',
                                           'last' => nil }])
      expect(raider('list').out).to match(/\Anightly +-  -  never run  missing from schedules\.yml\n\z/)
      expect(raider('remove', 'nightly').out).to eq("Removed nightly\n")
      expect(sandbox.plists).to eq([])
    end

    it 'removes what is left of a schedule that launchd already dropped, and warns about an entry it can not read' do
      add
      sandbox.system_state = { 'on' => {} }
      FileUtils.rm(agent_file)
      File.write(sandbox.path('.raider/schedules/schedules.yml'), YAML.dump('schedules' => [{ 'name' => 'nightly' }]))
      removed = raider('remove', 'nightly')

      expect(removed.out).to eq("Removed nightly (it was already gone from launchd)\n")
      expect(removed.err).to include('a launchd entry made from a different project path may remain')
      expect(sandbox.entries).to eq([])
    end

    it 'warns when .gitignore can not take the line, and schedules all the same' do
      FileUtils.mkdir_p(sandbox.path('.gitignore'))
      added = add

      expect([added.code, added.out]).to include(0)
      expect(added.err).to eq("Could not add .raider/schedules/ to .gitignore: .gitignore must be a file\n")
    end

    it 'refuses to follow a .gitignore that is a link' do
      File.write(File.join(sandbox.tmp, 'elsewhere'), "keep\n")
      File.symlink(File.join(sandbox.tmp, 'elsewhere'), sandbox.path('.gitignore'))

      expect(add.err).to include('.gitignore is a link')
      expect(File.read(File.join(sandbox.tmp, 'elsewhere'))).to eq("keep\n")
    end

    it 'keeps what .gitignore already holds' do
      sandbox.write('.gitignore', 'coverage/')
      add
      add

      expect(sandbox.read('.gitignore')).to eq("coverage/\n.raider/schedules/\n")
    end
  end

  describe 'what add and run refuse' do
    { %w[Bad-Name --every day --at 08:00] => 'Invalid schedule name "Bad-Name"',
      %w[n --every month --at 08:00] => 'Invalid every "month"',
      %w[n --every day] => 'Every day needs at',
      %w[n --every day --at 25:00] => 'Invalid at "25:00"',
      %w[n --every hour --at 5] => 'use :MM or HH:MM',
      %w[n --every week --at 08:00] => 'Every week needs on',
      %w[n --every day --at 08:00 --on mon] => 'on is only for every week',
      %w[n --every day --at 08:00 --retries 4] => 'use 0 to 3',
      %w[n --every day --at 08:00 --tag a b_spec.rb] => 'Use --tag or spec files, not both',
      %w[n --every day --at 08:00 --tag a;b] => 'Invalid tag',
      %w[n --every day --at 08:00 ../x_spec.rb] => 'use a path inside the project',
      %w[n --every day --at 08:00 spec/no_spec.rb] => 'spec/no_spec.rb not found' }.each do |args, message|
      it "exits 2 and touches nothing: #{message}" do
        refused = raider('add', *args)

        expect([refused.code, refused.out]).to eq([2, ''])
        expect(refused.err).to include(message)
        expect(sandbox.calls).to eq([])
        expect(File).not_to exist(sandbox.path('.raider'))
      end
    end

    it 'does not schedule a spec file that links out of the project' do
      File.write(File.join(sandbox.tmp, 'out_spec.rb'), '')
      File.symlink(File.join(sandbox.tmp, 'out_spec.rb'), sandbox.path('in_spec.rb'))

      expect(add('n', '--every', 'day', '--at', '08:00', 'in_spec.rb').err).to eq("in_spec.rb points outside the project\n")
    end

    it 'does not schedule a project whose Raider is missing or too old' do
      FileUtils.rm(sandbox.path('Gemfile.lock'))
      expect(add.err).to include('run bundle install first')
      sandbox.write('Gemfile.lock', "GEM\n  specs:\n    ruby_raider (4.1.0)\n")
      expect(add.err).to include('bundle update ruby_raider')
      FileUtils.rm(sandbox.path('Gemfile'))
      expect(add.err).to include('no Gemfile found')
    end

    it 'does not schedule on a system it has no scheduler for, or a shown browser on Linux' do
      expect(add(on: 'solaris').err).to eq("Scheduling tests is not supported on solaris\n")
      expect(add('n', '--every', 'day', '--at', '08:00', '--show-browser', on: 'linux').err).to include("isn't available for scheduled runs on Linux")
    end

    it 'names a project folder that is not there' do
      %w[list remove].each do |command|
        refused = raider(command, *('nightly' if command == 'remove'), '--project', '/no/such/folder')
        expect([refused.code, refused.err]).to eq([2, "Project folder not found: /no/such/folder\n"])
      end
      expect(add('n', '--every', 'day', '--at', '08:00', '--project', '/no/such/folder').code).to eq(2)
      expect(raider('run', 'n', '--project', '/no/such/folder').code).to eq(2)
    end

    it 'keeps an entry it can not read, such as one a newer Raider wrote, when it writes schedules.yml' do
      later = { 'name' => 'later', 'every' => 'month' }
      sandbox.write('.raider/schedules/schedules.yml', YAML.dump('schedules' => [later]))

      add
      expect(sandbox.entries.map { |entry| entry['name'] }).to eq(%w[later nightly])
      raider('remove', 'nightly')
      expect(sandbox.entries).to eq([later])
    end

    it 'does not overwrite a schedules.yml it does not understand' do
      sandbox.write('.raider/schedules/schedules.yml', "just text\n")

      expect(add.err).to eq(".raider/schedules/schedules.yml is not a schedules file: fix or remove it, then try again\n")
      expect(sandbox.read('.raider/schedules/schedules.yml')).to eq("just text\n")
      expect(sandbox.calls).to eq([])
    end

    it 'does not run an unknown schedule, trigger or an entry copied from another project' do
      add
      entry = sandbox.entries.first
      expect(raider('run', 'other').err).to include('No test schedule "other"')
      expect(raider('run', 'nightly', '--trigger', 'cron').err).to include('use manual or schedule')
      File.write(sandbox.path('.raider/schedules/schedules.yml'), YAML.dump('schedules' => [entry.merge('os_id' => "#{entry['os_id']}x")]))
      refused = raider('run', 'nightly')
      expect(refused.code).to eq(2)
      expect(refused.err).to include('No test schedule "nightly"')
    end
  end

  describe 'on Windows' do
    let(:task) { "\\RubyRaider\\#{os_id}" }

    # The days each kind may start on (0 is Sunday) and, as Task Scheduler reads them, how it repeats
    weekdays = %w[Monday Tuesday Wednesday Thursday Friday].map { |day| "          <#{day} />\n" }.join
    by_day = "      <ScheduleByDay>\n        <DaysInterval>1</DaysInterval>\n      </ScheduleByDay>\n"
    by_week = lambda do |days|
      "      <ScheduleByWeek>\n        <DaysOfWeek>\n#{days}        </DaysOfWeek>\n        <WeeksInterval>1</WeeksInterval>\n      </ScheduleByWeek>\n"
    end
    hourly = "      <Repetition>\n        <Interval>PT1H</Interval>\n        <Duration>P1D</Duration>\n      </Repetition>\n"
    windows = { 'hour' => [0..6, hourly, by_day], 'day' => [0..6, '', by_day], 'weekday' => [1..5, '', by_week.call(weekdays)],
                'week' => [[0], '', by_week.call("          <Sunday />\n")] }

    def task_xml(description, repetition, start, calendar)
      <<~XML
        <?xml version="1.0" encoding="UTF-16"?>
        <Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
          <RegistrationInfo>
            <Description>Ruby Raider schedule nightly (#{description})</Description>
            <URI>#{task}</URI>
          </RegistrationInfo>
          <Triggers>
            <CalendarTrigger>
        #{repetition}      <StartBoundary>#{start}</StartBoundary>
              <Enabled>true</Enabled>
        #{calendar}    </CalendarTrigger>
          </Triggers>
          <Principals>
            <Principal id="Author">
              <LogonType>InteractiveToken</LogonType>
              <RunLevel>LeastPrivilege</RunLevel>
            </Principal>
          </Principals>
          <Settings>
            <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
            <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
            <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
            <StartWhenAvailable>true</StartWhenAvailable>
            <Enabled>true</Enabled>
          </Settings>
          <Actions Context="Author">
            <Exec>
              <Command>#{RbConfig.ruby}</Command>
              <Arguments>.raider/schedules/start.rb BUNDLE exec raider schedule run nightly --project #{root} --trigger schedule</Arguments>
              <WorkingDirectory>#{root}</WorkingDirectory>
            </Exec>
          </Actions>
        </Task>
      XML
    end

    rules.each do |every, (args, description)|
      it "tells Task Scheduler exactly this task #{description}" do
        now = Time.now
        expect(raider('add', 'nightly', *args, on: 'mingw32').err).to eq('')
        xml = sandbox.calls.find { |call| call['argv'][1] == '/Create' }['xml']
        days, repetition, calendar = windows.fetch(every)
        start = xml[%r{<StartBoundary>(.*)</StartBoundary>}, 1]

        # schtasks needs the byte order mark of the UTF-16 file
        expect(xml).to start_with("\uFEFF")
        expect(xml.delete_prefix("\uFEFF").sub(%r{start\.rb \S+/bundle }, 'start.rb BUNDLE '))
          .to eq(task_xml(description, repetition, start, calendar))
        expect(start).to match(every == 'hour' ? /\A\d{4}-\d\d-\d\dT\d\d:20:00\z/ : /\A\d{4}-\d\d-\d\dT18:45:00\z/)
        expect(Time.strptime(start, '%Y-%m-%dT%H:%M:%S')).to be_between(now, now + (8 * 24 * 3600))
        expect(days).to include(Time.strptime(start, '%Y-%m-%dT%H:%M:%S').wday)
      end
    end

    def win(*args, **) = raider(*args, on: 'mingw32', **)

    it 'gives Task Scheduler the task as XML, lists it and deletes it' do
      added = win('add', 'nightly', '--every', 'week', '--on', 'sun', '--at', '18:45')

      expect([added.code, added.err]).to eq([0, ''])
      create = sandbox.calls.find { |call| call['argv'][1] == '/Create' }
      expect(create['argv'].values_at(1, 2, 3, 4, 6)).to eq(['/Create', '/TN', task, '/XML', '/F'])
      expect(create['argv'].first).to end_with('System32/schtasks.exe')
      xml = REXML::Document.new(create['xml'].delete_prefix("\uFEFF").sub('UTF-16', 'UTF-8'))
      text = ->(path) { REXML::XPath.first(xml, "//#{path}").text }
      expect(text.call('StartBoundary')).to match(/T18:45:00\z/)
      expect(REXML::XPath.first(xml, '//DaysOfWeek/Sunday')).not_to be_nil
      expect(text.call('WorkingDirectory')).to eq(root)
      # A run missed while the computer was off still happens, a battery neither stops nor prevents it, and never twice at once
      settings = %w[StartWhenAvailable DisallowStartIfOnBatteries StopIfGoingOnBatteries MultipleInstancesPolicy]
      expect(settings.map { |name| text.call(name) }).to eq(%w[true false false IgnoreNew])
      expect(text.call('Arguments')).to include('.raider/schedules/start.rb', "exec raider schedule run nightly --project #{root} --trigger schedule")
      expect(File).not_to exist(create['argv'][5])
      expect(state_of(on: 'mingw32')).to eq('ok')
      expect(win('remove', 'nightly').out).to eq("Removed nightly\n")
      expect(sandbox.system_state['on']).to eq({})
    end

    it 'repeats an hourly task and passes the captured Bundler settings to ruby.exe' do
      sandbox.env = { 'BUNDLE_WITHOUT' => 'development' }
      win('add', 'nightly', '--every', 'hour', '--at', ':20')
      xml = sandbox.calls.last['xml']

      expect(xml).to include('<Interval>PT1H</Interval>', 'BUNDLE_WITHOUT=development', 'ARGV.shift(Integer(ARGV.shift))')
      expect(xml).to match(/T\d\d:20:00</)
    end

    it 'says why a task could not be created, deleted or listed' do
      expect(win('add', 'nightly', '--every', 'day', '--at', '08:00', fail: '/Create').err).to eq("Task Scheduler could not create #{os_id}: ERROR: /Create refused\n")
      expect(sandbox.system_state['on']).to eq({})
      win('add', 'nightly', '--every', 'day', '--at', '08:00')
      expect(win('remove', 'nightly', fail: '/Delete').err).to eq("Task Scheduler could not delete #{os_id}: ERROR: /Delete refused\n")
      expect(sandbox.entries.size).to eq(1)
      expect(state_of(on: 'mingw32', fail: '/Query')).to eq('unknown (Task Scheduler could not list tasks: ERROR: /Query refused)')
      sandbox.system_state = { 'on' => {} }
      expect(win('remove', 'nightly').out).to include('already gone from Task Scheduler')
    end

    it 'refuses what Task Scheduler or ruby.exe would expand' do
      percent = ScheduleSandbox.new('50%off%').bare_project
      refused = percent.schedule('add', 'n', '--every', 'day', '--at', '08:00', on: 'mingw32')
      percent.remove

      expect(refused.err).to include('Task Scheduler would expand %off%')
      expect(win('add', 'n', '--every', 'day', '--at', '08:00', 'spec/[a]_spec.rb').err).to include('rename the file or use a tag')
    end
  end

  describe 'on Linux with systemd' do
    let(:units) { File.join(sandbox.home, '.config/systemd/user') }

    def linux(*args, **) = raider(*args, on: 'linux', **)

    calendars = { 'hour' => '*-*-* *:20:00', 'day' => '*-*-* 18:45:00', 'weekday' => 'Mon..Fri *-*-* 18:45:00',
                  'week' => 'Sun *-*-* 18:45:00' }

    rules.each do |every, (args, description)|
      # The whole of both files is the expectation
      it "gives systemd exactly this service and timer #{description}" do # rubocop:disable RSpec/ExampleLength
        expect(linux('add', 'nightly', *args).err).to eq('')
        service = File.read("#{units}/#{os_id}.service", encoding: Encoding::UTF_8)
        bundle = service[%r{start\.rb" "([^"]+/bundle)"}, 1]
        path = [File.dirname(RbConfig.ruby), File.dirname(bundle), '/usr/bin', '/bin'].uniq.join(':')
        log = "#{root}/.raider/schedules/nightly/scheduler.log"
        words = [RbConfig.ruby, '.raider/schedules/start.rb', bundle, 'exec', 'raider', 'schedule', 'run', 'nightly',
                 '--project', root, '--trigger', 'schedule']

        # The gem and Bundler settings of the computer that runs the tests may come besides these
        expect(service.lines.grep(/\AEnvironment=(?!"(GEM|BUNDLE)_)/))
          .to eq([%(Environment="PATH=#{path}"\n), %(Environment="LANG=en_US.UTF-8"\n)])
        expect(service.lines.grep_v(/\AEnvironment=/).join).to eq(<<~UNIT)
          [Unit]
          Description=raider schedule nightly

          [Service]
          Type=oneshot
          WorkingDirectory=#{root}
          ExecStart=#{words.map { |word| %("#{word}") }.join(' ')}
          StandardOutput=append:#{log}
          StandardError=append:#{log}
        UNIT
        expect(File.read("#{units}/#{os_id}.timer")).to eq(<<~UNIT)
          [Unit]
          Description=raider schedule nightly schedule

          [Timer]
          OnCalendar=#{calendars.fetch(every)}
          Persistent=true

          [Install]
          WantedBy=timers.target
        UNIT
      end
    end

    it 'writes a service and a timer, enables the timer and takes both away again' do
      added = linux('add', 'nightly', '--every', 'week', '--on', 'fri', '--at', '08:15')

      expect([added.code, added.err]).to eq([0, ''])
      service = File.read("#{units}/#{os_id}.service")
      expect(service).to include("WorkingDirectory=#{root}\n", %("nightly" "--project" "#{root}" "--trigger" "schedule"),
                                 "StandardOutput=append:#{root}/.raider/schedules/nightly/scheduler.log")
      expect(File.read("#{units}/#{os_id}.timer")).to include("OnCalendar=Fri *-*-* 08:15:00\nPersistent=true")
      expect(argv_of(sandbox.calls)).to include(%w[systemctl --user daemon-reload], ['systemctl', '--user', 'enable', '--now', "#{os_id}.timer"])
      expect(state_of(on: 'linux')).to eq('ok')

      expect(linux('remove', 'nightly').out).to eq("Removed nightly\n")
      expect(argv_of(sandbox.calls)).to include(['systemctl', '--user', 'disable', '--now', "#{os_id}.timer"])
      expect(Dir.children(units)).to eq([])
    end

    it 'leaves no unit behind when the timer can not be enabled' do
      refused = linux('add', 'nightly', '--every', 'day', '--at', '08:00', fail: 'enable')

      expect(refused.err).to eq("systemd could not enable #{os_id}: Failed to enable\n")
      expect(Dir.children(units)).to eq([])
    end

    it 'says when systemd can not reload' do
      linux('add', 'nightly', '--every', 'hour', '--at', ':05')
      expect(File.read("#{units}/#{os_id}.timer")).to include('OnCalendar=*-*-* *:05:00')

      expect(linux('remove', 'nightly', fail: 'daemon-reload').err).to include('systemd could not reload after removing')
    end

    it 'keeps a timer it can not reach from a session without systemd' do
      linux('add', 'nightly', '--every', 'day', '--at', '08:00')

      expect(state_of(on: 'linux', fail: 'show-environment')).to eq('ok')
      refused = linux('remove', 'nightly', fail: 'show-environment')
      expect(refused.err).to include('This schedule is a systemd timer; run raider schedule remove nightly')
      expect(sandbox.entries.size).to eq(1)
    end

    it 'refuses a project folder systemd can not use' do
      odd = ScheduleSandbox.new('ends ').bare_project
      refused = odd.schedule('add', 'n', '--every', 'day', '--at', '08:00', on: 'linux')
      odd.remove

      expect(refused.err).to include('it ends in whitespace or a backslash')
    end
  end

  describe 'on Linux with cron' do
    let(:others) { "MAILTO=me\n0 1 * * * /usr/bin/true\n" }

    def cron(*args, fail: nil) = raider(*args, on: 'linux', fail: ['show-environment', fail].compact.join(','))

    def table = sandbox.system_state['crontab']

    before do
      sandbox.system_state = { 'on' => {}, 'crontab' => others }
    end

    it 'puts its line above the other lines, says missed runs are skipped and takes only its own away' do
      added = cron('add', 'nightly', '--every', 'weekday', '--at', '08:15')

      expect([added.code, added.err]).to eq([0, ''])
      expect(table.lines.first).to eq("# raider-schedule #{os_id}\n")
      expect(table.lines[1]).to start_with("15 8 * * 1-5 cd #{root} && /usr/bin/env ")
      expect(table.lines[1]).to include("schedule run nightly --project #{root} --trigger schedule >> #{root}/.raider/schedules/nightly/scheduler.log 2>&1")
      expect(table).to end_with(others)
      expect(cron('list').out.lines.last).to eq("(cron: missed runs are skipped)\n")

      expect(cron('remove', 'nightly').out).to eq("Removed nightly\n")
      expect(table).to eq(others)
    end

    it 'writes the minute, hour and day of each rule' do
      cron('add', 'hourly', '--every', 'hour', '--at', ':07')
      cron('add', 'daily', '--every', 'day', '--at', '23:59')
      cron('add', 'sunday', '--every', 'week', '--on', 'sun', '--at', '01:02')

      expect(table.lines.values_at(1, 3, 5).map { |line| line.split(' cd ').first }).to eq(['2 1 * * 0', '59 23 * * *', '7 * * * *'])
    end

    it 'says why the crontab could not be changed' do
      expect(cron('add', 'nightly', '--every', 'day', '--at', '08:00', fail: 'crontab-save').err).to include('cron could not save the crontab')
      expect(table).to eq(others)
      expect(cron('list', fail: 'crontab-read').code).to eq(0)
      expect(cron('add', 'n', '--every', 'day', '--at', '08:00', fail: 'crontab-read').err).to include('cron could not read the crontab')
    end

    it 'refuses a line cron would cut off' do
      long = ScheduleSandbox.new("#{'p' * 200}/#{'q' * 200}").bare_project
      refused = long.schedule('add', 'n', '--every', 'day', '--at', '08:00', on: 'linux', fail: 'show-environment')
      long.remove

      expect(refused.err).to match(/its crontab line is \d+ bytes, over 990/)
    end
  end

  describe 'in a folder whose name means something to a shell, XML and unit files' do
    let(:sandbox) { ScheduleSandbox.new("Tom's R&D <1> $HOME %h") }

    def add_here(**) = raider('add', 'nightly', 'spec/passing_spec.rb', '--every', 'day', '--at', '08:00', **)

    it 'runs from the LaunchAgent and from the crontab line' do
      RunnableProject.copy_to(sandbox)
      add_here
      expect(sandbox.launch_agent('nightly')['WorkingDirectory']).to eq(root)
      expect(sandbox.launch('nightly')).to eq(0)

      add_here(on: 'linux', fail: 'show-environment')
      command = sandbox.system_state['crontab'].lines[1].split(' ', 6).last
      expect(sandbox.run(['/bin/sh', '-c', command]).code).to eq(0)
      expect(sandbox.runs('nightly').map { |run| run['status'] }).to eq(%w[passed passed])
    end

    it 'escapes it for systemd and Task Scheduler' do
      sandbox.bare_project.write('spec/passing_spec.rb', '')
      added = add_here(on: 'linux')
      expect(added.err).to eq('')
      service = File.read(Dir.glob("#{sandbox.home}/.config/systemd/user/*.service").first)
      # systemd reads %% as a % and, in the command only, $$ as a $
      expect(service).to include(%("--project" "#{root.sub('$', '$$').sub('%', '%%')}" "--trigger"),
                                 "WorkingDirectory=#{root.sub('%', '%%')}\n")

      add_here(on: 'mingw32')
      xml = REXML::Document.new(sandbox.calls.last['xml'].delete_prefix("\uFEFF").sub('UTF-16', 'UTF-8'))
      expect(REXML::XPath.first(xml, '//WorkingDirectory').text).to eq(root)
      expect(REXML::XPath.first(xml, '//Arguments').text).to include(%(--project "#{root}" --trigger schedule))
    end
  end

  describe 'the schedules Ruby Raider 4.1 made' do
    let(:old_id) { os_id.sub('.schedule.', '.flow.').sub('nightly', 'old') }
    let(:old_agent) { File.join(sandbox.home, 'Library/LaunchAgents', "#{old_id}.plist") }

    before do
      sandbox.write('.raider/flows/schedules.yml', YAML.dump('schedules' => [{ 'name' => 'old', 'os_id' => old_id }]))
      FileUtils.mkdir_p(File.dirname(old_agent))
      File.write(old_agent, '')
      sandbox.system_state = { 'on' => { old_id => true } }
    end

    it 'are removed by the next schedule command, which says so' do
      list = raider('list', '--json')
      notice = "Removed 1 schedule made with Ruby Raider 4.1 (old); it can't run in 4.2. Add it again with raider schedule add."

      expect([list.code, list.err]).to eq([0, "#{notice}\n"])
      expect(JSON.parse(list.out)).to eq('notice' => notice, 'schedules' => [])
      expect(File).not_to exist(old_agent)
      expect(File).not_to exist(sandbox.path('.raider/flows/schedules.yml'))
      expect(sandbox.system_state['on']).to eq({})
    end

    it 'are kept in schedules.yml when launchd will not let them go' do
      File.delete(old_agent)
      FileUtils.mkdir_p("#{old_agent}/x")
      list = raider('list')

      expect(list.code).to eq(0)
      expect(list.err).to include('Could not remove 1 schedule made with Ruby Raider 4.1 (old: Could not remove')
      expect(File).to exist(sandbox.path('.raider/flows/schedules.yml'))
    end

    it 'remove themselves when their old OS entry fires, and exit 2' do
      fired = sandbox.run([RbConfig.ruby, File.join(ScheduleSandbox::ROOT, 'bin/raider'), 'flow', 'run', 'old', '--project', root])

      expect(fired.code).to eq(2)
      expect(fired.err).to include('Removed 1 schedule made with Ruby Raider 4.1 (old)')
      expect(File).not_to exist(old_agent)
      again = sandbox.run([RbConfig.ruby, File.join(ScheduleSandbox::ROOT, 'bin/raider'), 'flow', 'run', 'old', "--project=#{root}"])
      expect([again.code, again.err]).to include(2)
      expect(again.err).to include('none was found')
    end
  end

  describe 'a run' do
    let(:sandbox) { ScheduleSandbox.new }
    let(:log) { sandbox.path('.raider/schedules/nightly/scheduler.log') }

    before { RunnableProject.copy_to(sandbox) }

    def scheduled(*args)
      added = add('nightly', '--every', 'day', '--at', '08:00', *args)
      raise added.err unless added.code.zero?

      sandbox.forget_calls
    end

    def wait_for_the_slow_test
      600.times do
        return if File.exist?(sandbox.path('slow.started'))

        sleep 0.1
      end
      raise 'the slow test did not start within a minute'
    end

    def last_run = sandbox.runs('nightly').last

    def notifications = sandbox.calls.select { |call| call['argv'].first == '/usr/bin/osascript' }.map { |call| call['argv'].last(2) }

    it 'started by launchd passes, and writes its log, result, report and list row' do
      scheduled('spec/passing_spec.rb', '--notify')

      expect(sandbox.launch('nightly')).to eq(0)
      expect(File.read(log)).to include('Schedule nightly passed: 2 tests')
      expect(last_run).to include('status' => 'passed', 'trigger' => 'schedule', 'report_copy' => '.raider/schedules/nightly/last',
                                  'counts' => { 'total' => 2, 'passed' => 2, 'failed' => 0, 'skipped' => 0 })
      report = JSON.parse(sandbox.read('.raider/schedules/nightly/last/run.json'))
      expect(report['results'].map { |result| result['status'] }).to eq(%w[passed passed])
      expect(sandbox.read('.raider/schedules/nightly/last/index.html')).to include('<html')
      expect(File).not_to exist(sandbox.path('.raider/schedules/running.json'))
      expect(notifications).to eq([])
      expect(raider('list').out).to include("passed  #{last_run['finished_at']}  ok")
      expect(listed['schedules'].first['last']).to include('status' => 'passed', 'trigger' => 'schedule')
    end

    it 'that fails exits 1, keeps the attachments and notifies' do
      scheduled('spec/failing_spec.rb', '--notify')

      expect(sandbox.launch('nightly')).to eq(1)
      expect(File.read(log)).to include('Schedule nightly failed: 1 of 1 test failed')
      expect(last_run).to include('status' => 'failed', 'counts' => { 'total' => 1, 'passed' => 0, 'failed' => 1, 'skipped' => 0 })
      expect(Dir.glob(sandbox.path('.raider/schedules/nightly/last/attachments/**/*')).select { |file| File.file?(file) }).not_to be_empty
      expect(notifications).to eq([['Ruby Raider: nightly failed', '1 of 1 test failed']])
      expect(listed['schedules'].first['last']['counts']).to eq('total' => 1, 'passed' => 0, 'failed' => 1, 'skipped' => 0)
    end

    it 'notifies nobody who did not ask, also when the gems are missing' do
      scheduled('spec/failing_spec.rb')
      expect(sandbox.launch('nightly')).to eq(1)

      File.write(sandbox.path('Gemfile'), "gem 'not_a_gem_anywhere'\n", mode: 'a')
      expect(sandbox.launch('nightly')).to eq(2)
      expect(last_run['reason']).to eq('gems_missing')
      expect(notifications).to eq([])
    end

    it 'runs every listed spec file' do
      scheduled('spec/passing_spec.rb', 'spec/failing_spec.rb')

      expect(raider('run', 'nightly').code).to eq(1)
      expect(last_run['counts']).to eq('total' => 3, 'passed' => 2, 'failed' => 1, 'skipped' => 0)
    end

    it 'is no pass when rspec fails although no test did' do
      scheduled('crash/teardown_spec.rb', '--notify')

      expect(sandbox.launch('nightly')).to eq(2)
      expect(last_run).to include('status' => 'setup_error', 'counts' => include('passed' => 1, 'failed' => 0))
      expect(notifications.size).to eq(1)
    end

    it 'counts quarantined tests as failed, and pending and skipped ones as skipped' do
      scheduled('crash/quarantine_spec.rb')

      expect(raider('run', 'nightly').out).to include('failed: 1 of 4 tests failed')
      expect(last_run['counts']).to eq('total' => 4, 'passed' => 1, 'failed' => 1, 'skipped' => 2)
    end

    it 'keeps nothing of the report before in its copy' do
      scheduled('spec/passing_spec.rb')
      sandbox.write('.raider/schedules/nightly/last/from_before.txt', '')
      raider('run', 'nightly')

      expect(Dir.children(sandbox.path('.raider/schedules/nightly/last'))).to include('run.json')
      expect(File).not_to exist(sandbox.path('.raider/schedules/nightly/last/from_before.txt'))
    end

    it 'uses the Gemfile of the project, also when the user\'s Bundler settings name another' do
      scheduled('crash/env_spec.rb')
      other = File.join(sandbox.tmp, 'other.gemfile')
      File.write(other, "source 'https://rubygems.org'\n")
      FileUtils.mkdir_p(File.join(sandbox.home, '.bundle'))
      File.write(File.join(sandbox.home, '.bundle/config'), YAML.dump('BUNDLE_GEMFILE' => other))

      expect(raider('run', 'nightly').code).to eq(0)
      expect(JSON.parse(sandbox.read('env.json'))['BUNDLE_GEMFILE']).to eq(sandbox.path('Gemfile'))
    end

    it 'by hand gets the gems, Bundler settings and browser choice of the schedule, not those of the shell' do
      gems = File.join(sandbox.tmp, 'gems')
      dirs = [gems, *ScheduleSandbox.gem_dirs.values_at(:extra, :plain).flatten].join(File::PATH_SEPARATOR)
      sandbox.env = { 'GEM_HOME' => gems, 'GEM_PATH' => dirs, 'BUNDLE_WITHOUT' => 'never_installed' }
      sandbox.write('helpers/driver_helper.rb', "require 'ruby_raider/runtime'\n")
      scheduled('crash/env_spec.rb', '--show-browser')

      sandbox.env = {}
      raider('run', 'nightly', extra: { 'HEADLESS' => 'true', 'BUNDLE_WITHOUT' => 'shells_own', 'RSPEC_RETRY_RETRY_COUNT' => '5',
                                        'BUNDLE_AUTO_INSTALL' => 'true' })
      seen = JSON.parse(sandbox.read('env.json'))

      expect(seen.values_at('GEM_HOME', 'BUNDLE_WITHOUT')).to eq([gems, 'never_installed'])
      expect(seen['GEM_PATH']).to start_with(gems)
      # A scheduled test run never installs gems, whatever the shell says
      expect(seen['BUNDLE_AUTO_INSTALL']).to eq('false')
      expect(seen.values_at('HEADLESS', 'RAIDER_SHOW_BROWSER', 'RSPEC_RETRY_RETRY_COUNT')).to eq([nil, '1', nil])
    end

    it 'by hand runs the tag, and retries a flaky test as often as asked' do
      scheduled('--tag', 'smoke')
      tagged = raider('run', 'nightly')
      expect([tagged.code, tagged.out.lines.last]).to eq([0, "Schedule nightly passed: 2 tests\n"])
      expect(last_run['trigger']).to eq('manual')

      scheduled('spec/flaky_spec.rb')
      expect(raider('run', 'nightly').code).to eq(1)
      FileUtils.rm(sandbox.path('flaky.tried'))
      scheduled('spec/flaky_spec.rb', '--retries', '1')
      expect(raider('run', 'nightly').code).to eq(0)
    end

    it 'is refused as busy while another is going, and the first one finishes' do
      scheduled('spec/slow_spec.rb', '--notify')
      first = Thread.new { raider('run', 'nightly') }
      wait_for_the_slow_test
      second = raider('run', 'nightly')
      meanwhile = listed['schedules'].first['last']
      sandbox.write('slow.release', '')

      expect([second.code, second.out]).to eq([3, "Schedule nightly is already running\n"])
      # A refused run is no result
      expect(meanwhile).to be_nil
      expect(first.value.code).to eq(0)
      expect(sandbox.runs('nightly').map { |run| run['status'] }).to eq(%w[busy passed])
      expect(notifications).to eq([])
      expect(listed['schedules'].first['last']['status']).to eq('passed')
    end

    it 'stopped with TERM records a setup error and frees the lock' do
      scheduled('spec/slow_spec.rb', '--notify')
      out = File.join(sandbox.tmp, 'stopped.log')
      code = sandbox.unbundled do
        argv = [RbConfig.ruby, File.join(ScheduleSandbox::ROOT, 'bin/raider'), 'schedule', 'run', 'nightly']
        pid = Process.spawn(sandbox.process_env, *argv, chdir: root, out: out, err: out)
        wait_for_the_slow_test
        Process.kill('TERM', pid)
        Process.wait2(pid).last.exitstatus
      end

      expect(code).to eq(2)
      expect(File.read(out)).to include('Schedule nightly was stopped')
      expect(last_run['status']).to eq('setup_error')
      # rspec got the stop too: it did not go on to the next test
      expect(File).not_to exist(sandbox.path('slow.went_on'))
      expect(File).not_to exist(sandbox.path('.raider/schedules/running.json'))
      expect(notifications).to eq([])
    end

    it 'of a spec file that is gone is a setup error that says what to do' do
      scheduled('spec/passing_spec.rb', '--notify')
      FileUtils.rm(sandbox.path('spec/passing_spec.rb'))
      run = raider('run', 'nightly')

      expect([run.code, run.out]).to eq([2, "Schedule nightly could not start: spec/passing_spec.rb not found: remove the schedule or add it again\n"])
      expect(last_run['status']).to eq('setup_error')
      expect(notifications).to eq([['Ruby Raider: nightly failed', 'Could not start: spec/passing_spec.rb not found']])
    end

    it 'that dies before its report does not count the report of the run before' do
      scheduled('crash/crash_spec.rb')
      sandbox.write('raider-results/run.json', JSON.generate('run' => { 'started_at' => (Time.now - 3600).utc.iso8601 },
                                                             'results' => [{ 'status' => 'passed' }]))

      expect(raider('run', 'nightly').code).to eq(2)
      expect(last_run).to include('status' => 'setup_error', 'counts' => include('total' => 0))
      expect(last_run).not_to have_key('report_copy')
    end

    it 'that runs no test is a setup error that points at its output' do
      scheduled('--tag', 'nothing', '--notify')

      expect(sandbox.launch('nightly')).to eq(2)
      expect(File.read(log)).to include('could not start: see .raider/schedules/nightly/scheduler.log')
      expect(raider('run', 'nightly').out).to include("could not start: see the run output\n")
    end

    it 'with gems missing installs nothing, records why and notifies' do
      scheduled('--notify')
      File.write(sandbox.path('Gemfile'), "gem 'not_a_gem_anywhere'\n", mode: 'a')
      lock = sandbox.read('Gemfile.lock')

      expect(sandbox.launch('nightly')).to eq(2)
      expect(File.read(log)).to include('Schedule nightly could not start: some gems are not installed. Run bundle install in the project.')
      expect(last_run).to include('status' => 'setup_error', 'reason' => 'gems_missing')
      expect(raider('list').out).to include('setup_error (gems missing: run bundle install)')
      expect(notifications).to eq([['Ruby Raider: nightly failed', 'Could not start: some gems are not installed. Run bundle install in the project.']])
      expect(sandbox.read('Gemfile.lock')).to eq(lock)
    end

    it 'moves a scheduler.log over 1 MiB aside, only when launchd started it' do
      scheduled('spec/passing_spec.rb')
      FileUtils.mkdir_p(File.dirname(log))
      File.write(log, 'x' * ((1024 * 1024) + 1))
      raider('run', 'nightly')
      expect(File).not_to exist("#{log}.1")

      sandbox.launch('nightly')
      expect(File.size("#{log}.1")).to be > 1024 * 1024
    end

    it 'keeps the last 50 results' do
      scheduled('spec/passing_spec.rb')
      sandbox.write('.raider/schedules/nightly/runs.jsonl', (1..50).map { |n| %({"run_id":"#{n}","status":"passed"}\n) }.join)
      raider('run', 'nightly')

      expect(sandbox.runs('nightly').size).to eq(50)
      expect(sandbox.runs('nightly').first['run_id']).to eq('2')
    end

    it 'says it could not record a run when the run log is a link, and keeps the result' do
      scheduled('spec/passing_spec.rb')
      File.write(File.join(sandbox.tmp, 'elsewhere'), '')
      File.symlink(File.join(sandbox.tmp, 'elsewhere'), sandbox.path('.raider/schedules/nightly/runs.jsonl'))
      run = raider('run', 'nightly')

      expect(run.code).to eq(0)
      expect(run.err).to include("Could not record the run: runs.jsonl must be a file, not a link\n")
      expect(File.read(File.join(sandbox.tmp, 'elsewhere'))).to eq('')
    end

    it 'is busy while another run holds the lock, also before running.json is there' do
      scheduled('spec/passing_spec.rb')
      expect(raider('run', 'nightly').code).to eq(0)
      File.open(sandbox.path('.raider/schedules/run.lock'), File::RDWR | File::CREAT) do |lock|
        lock.flock(File::LOCK_EX)
        expect(raider('run', 'nightly').code).to eq(3)
      end
      expect(sandbox.runs('nightly').last['status']).to eq('busy')
      expect(listed['schedules'].first['last']['status']).to eq('passed')
      expect(raider('run', 'nightly').code).to eq(0)
    end

    it 'leaves the run of a live process alone, and takes over from one that died' do
      scheduled('spec/passing_spec.rb')
      running = sandbox.path('.raider/schedules/running.json')
      File.write(running, JSON.generate('pid' => Process.pid, 'run_id' => 'desktop'))

      expect(raider('run', 'nightly').code).to eq(3)
      expect(JSON.parse(File.read(running))['run_id']).to eq('desktop')

      dead = Process.spawn('true')
      Process.wait(dead)
      File.write(running, JSON.generate('pid' => dead, 'run_id' => 'crashed'))
      expect(raider('run', 'nightly').code).to eq(0)
      expect(Dir.children(File.dirname(running)).grep(/running/)).to eq([])
    end

    it 'that fails notifies with notify-send on Linux and PowerShell on Windows' do
      scheduled('spec/failing_spec.rb', '--notify')

      raider('run', 'nightly', on: 'linux')
      raider('run', 'nightly', on: 'mingw32')
      linux, windows = sandbox.calls
      expect(linux['argv']).to eq(['notify-send', '--app-name=Ruby Raider', '--', 'Ruby Raider: nightly failed', '1 of 1 test failed'])
      expect(windows['argv'].first).to end_with('powershell.exe')
      expect(windows['env']).to eq('RAIDER_NOTIFY_TITLE' => 'Ruby Raider: nightly failed', 'RAIDER_NOTIFY_MESSAGE' => '1 of 1 test failed')
    end

    it 'keeps its exit code when the notification can not be shown' do
      scheduled('spec/failing_spec.rb', '--notify')
      run = raider('run', 'nightly', fail: 'notify')

      expect(run.code).to eq(1)
      expect(run.err).to include('Could not show a desktop notification: no desktop here')
    end

    it 'started by cron runs the crontab line as it is written' do
      raider('add', 'nightly', '--every', 'day', '--at', '08:00', 'spec/passing_spec.rb', on: 'linux', fail: 'show-environment')
      command = sandbox.system_state['crontab'].lines[1].split(' ', 6).last
      ran = sandbox.run(['/bin/sh', '-c', command])

      expect(ran.code).to eq(0)
      expect(File.read(log)).to include('Schedule nightly passed: 2 tests')
    end
  end
end
# rubocop:enable RSpec/MultipleExpectations
