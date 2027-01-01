# frozen_string_literal: true

require_relative '../support/schedule_sandbox'

# `raider schedule` from the command to the result, in a project made by `raider new`, with a real headless
# Chrome. Only the operating system's scheduler and notifications are stand-ins, and HOME is temporary.
# The generated project is made once, and each run is checked by its exit code, log, result and calls
# rubocop:disable RSpec/InstanceVariable, RSpec/MultipleExpectations
RSpec.describe 'raider schedule in a generated project', :browser do
  page = '<title>Shop</title><h1 id="title">Welcome</h1>'
  spec = lambda do |expected|
    <<~RUBY
      describe 'the shop page' do
        it 'greets the visitor' do
          driver.navigate.to "file://\#{File.expand_path('../page.html', __dir__)}"
          expect(driver.find_element(id: 'title').text).to eq('#{expected}')
        end
      end
    RUBY
  end

  # The generated project is slow to make and install, so every example shares it
  before(:all) do # rubocop:disable RSpec/BeforeAfterAll
    # Named or on PATH only: Selenium's own lookup reads the real home folder and can download one
    driver = ENV.fetch('SE_CHROMEDRIVER', '')
    driver = ENV.fetch('PATH').split(File::PATH_SEPARATOR).map { |dir| File.join(dir, 'chromedriver') }.find { File.executable?(_1) } if driver.empty?
    skip 'set SE_CHROMEDRIVER, or put chromedriver on PATH' unless driver

    @sandbox = ScheduleSandbox.new('web')
    FileUtils.rm_rf(@sandbox.project)
    made = @sandbox.run([RbConfig.ruby, File.join(ScheduleSandbox::ROOT, 'bin/raider'), 'new', 'web', '-p', 'framework:rspec', 'automation:selenium'],
                        chdir: @sandbox.tmp)
    raise "raider new failed: #{made.out}#{made.err}" unless made.code.zero?

    gemfile = @sandbox.read('Gemfile').sub(/^gem 'ruby_raider'.*$/, "gem 'ruby_raider', path: '#{ScheduleSandbox::ROOT}'")
    @sandbox.write('Gemfile', gemfile)
    @sandbox.write('config/config.yml', @sandbox.read('config/config.yml').sub(/^video:\n  enabled: true/, "video:\n  enabled: false"))
    @sandbox.write('page.html', page)
    @sandbox.write('spec/greeting_spec.rb', spec.call('Welcome'))
    @sandbox.write('spec/goodbye_spec.rb', spec.call('Goodbye'))
    RunnableProject.install(@sandbox.project)
    @sandbox.env = { 'SE_CHROMEDRIVER' => driver, 'SE_OFFLINE' => 'true', 'SE_AVOID_STATS' => 'true',
                     'SE_CACHE_PATH' => File.join(@sandbox.home, 'selenium') }
  end

  after(:all) { @sandbox&.remove } # rubocop:disable RSpec/BeforeAfterAll

  let(:sandbox) { @sandbox }

  before do
    sandbox.forget_calls
    sandbox.system_state = { 'on' => {}, 'crontab' => nil }
  end

  def raider(*args, **) = sandbox.schedule(*args, **)

  def add(name, file, *options, **)
    added = raider('add', name, "spec/#{file}_spec.rb", '--every', 'day', '--at', '08:00', *options, **)
    expect([added.code, added.out + added.err]).to match([0, /\A(Scheduled|Replaced) #{name}: every day at 08:00, next run /])
  end

  def log(name) = sandbox.read(".raider/schedules/#{name}/scheduler.log")

  def report(name) = JSON.parse(sandbox.read(".raider/schedules/#{name}/last/run.json"))['results']

  def row(name) = JSON.parse(raider('list', '--json').out)['schedules'].find { |schedule| schedule['name'] == name }

  it 'runs a passing test in the browser when the scheduler starts it' do
    add('greeting', 'greeting', '--notify')

    expect(sandbox.launch('greeting')).to eq(0)
    expect(log('greeting')).to include('greets the visitor', '1 example, 0 failures', 'Schedule greeting passed: 1 test')
    expect(report('greeting').map { |result| result['status'] }).to eq(%w[passed])
    expect(sandbox.runs('greeting').last).to include('status' => 'passed', 'trigger' => 'schedule')
    expect(row('greeting')).to include('os_state' => 'ok', 'last' => include('status' => 'passed'))
    expect(sandbox.calls.map { |call| call['argv'].first }).not_to include('/usr/bin/osascript')
  end

  it 'reports a failing test with its picture, exit code 1 and a notification' do
    add('goodbye', 'goodbye', '--notify')

    expect(sandbox.launch('goodbye')).to eq(1)
    expect(log('goodbye')).to include('expected: "Goodbye"', 'got: "Welcome"', 'Schedule goodbye failed: 1 of 1 test failed')
    expect(report('goodbye').map { |result| result['status'] }).to eq(%w[failed])
    expect(Dir.glob(sandbox.path('.raider/schedules/goodbye/last/attachments/**/*.png'))).not_to be_empty
    expect(sandbox.runs('goodbye').last).to include('status' => 'failed', 'counts' => include('failed' => 1))
    expect(sandbox.calls.last['argv'].last(2)).to eq(['Ruby Raider: goodbye failed', '1 of 1 test failed'])
  end

  it 'runs by hand, then removes the schedule from the system and the project' do
    add('by_hand', 'greeting')
    run = raider('run', 'by_hand')

    expect(run.code).to eq(0)
    expect(run.out).to include('Schedule by_hand passed: 1 test')
    expect(raider('list').out).to match(%r{^by_hand +spec/greeting_spec\.rb, every day at 08:00 .*passed .* ok$})
    expect(raider('remove', 'by_hand').out).to eq("Removed by_hand\n")
    expect(sandbox.plists.grep(/by_hand/)).to eq([])
    expect(raider('run', 'by_hand').code).to eq(2)
  end

  it 'runs from the line it gives cron on Linux without systemd' do
    add('from_cron', 'greeting', on: 'linux', fail: 'show-environment')
    command = sandbox.system_state['crontab'].lines[1].split(' ', 6).last

    expect(sandbox.run(['/bin/sh', '-c', command]).code).to eq(0)
    expect(log('from_cron')).to include('Schedule from_cron passed: 1 test')
    expect(raider('remove', 'from_cron', on: 'linux', fail: 'show-environment').out).to eq("Removed from_cron\n")
    expect(sandbox.system_state['crontab']).to eq('')
  end

  it 'registers, lists and deletes systemd timers and Windows tasks' do
    { 'linux' => 'systemd', 'mingw32' => 'Task Scheduler' }.each_key do |host|
      add('elsewhere', 'greeting', on: host)
      expect(raider('list', on: host).out).to match(/^elsewhere .* ok$/)
      expect(raider('remove', 'elsewhere', on: host).out).to eq("Removed elsewhere\n")
      expect(sandbox.system_state['on']).to eq({})
    end
    expect(sandbox.calls.map { |call| File.basename(call['argv'].first) }).to include('systemctl', 'schtasks.exe')
  end

  it 'refuses a schedule it can not make, and leaves the system alone' do
    refused = raider('add', 'bad', 'spec/no_spec.rb', '--every', 'day', '--at', '08:00')

    expect([refused.code, refused.err]).to eq([2, "spec/no_spec.rb not found\n"])
    expect(sandbox.calls).to eq([])
  end
end
# rubocop:enable RSpec/InstanceVariable, RSpec/MultipleExpectations
