# frozen_string_literal: true

require 'bundler'
require 'json'
require 'open3'
require 'rbconfig'
require 'rubygems/package'
require 'stringio'
require 'tmpdir'
require_relative '../../../lib/utilities/schedules/os/task_scheduler'
require_relative '../../../lib/utilities/schedules/run_log'
require_relative '../../../lib/utilities/schedules/schedule'
require_relative '../../../lib/utilities/schedules/schedule_store'
require_relative '../../../lib/utilities/schedules/start_refusal'
require_relative '../../../lib/utilities/schedules/starter'

# What the OS entry runs first, as its own process: the OS scheduler is never touched
RSpec.describe RubyRaider::Schedules::Starter do
  let(:dir) { File.realpath(Dir.mktmpdir('schedules-starter')) }
  let(:project) { RubyRaider::Schedules::Project.new(dir) }
  let(:schedule) do
    RubyRaider::Schedules::Schedule.build(project: project, name: 'nightly', every: 'day', at: '08:00', host_os: 'darwin')
  end
  let(:runs) { RubyRaider::Schedules::RunLog.new(project, 'nightly') }
  # Plays bundle: `check` answers with check.status, anything else prints what it was given
  let(:bundle) do
    File.join(dir, 'bundle').tap do |file|
      File.write(file, <<~RUBY)
        File.write(File.join(#{dir.inspect}, 'calls'), ARGV.join(' ') + "\\n", mode: 'a')
        if ARGV == ['check']
          puts 'bundle check says'
          exit File.read(File.join(#{dir.inspect}, 'check.status')).to_i
        end
        puts "ran \#{$0} with \#{ARGV.join(' ')}, loaded: \#{defined?(JSON).inspect} \#{defined?(RubyRaider).inspect}"
        exit 1
      RUBY
    end
  end

  before { described_class.install(project) }

  after { FileUtils.rm_rf(dir) }

  # The entry's own command with the stand-in for bundle: [output, exit status]
  def start(status)
    File.write(File.join(dir, 'check.status'), status.to_s)
    argv = schedule.argv.map { |arg| arg == schedule.bundle ? bundle : arg }
    output, process = Bundler.with_unbundled_env { Open3.capture2e(*argv, chdir: dir) }
    [output, process.exitstatus]
  end

  def calls = File.readlines(File.join(dir, 'calls'), chomp: true)

  def save = RubyRaider::Schedules::ScheduleStore.new(project).save(schedule)

  it 'hands over to bundle exec when the gems are there, with nothing loaded that could clash with the project' do
    save
    given = "exec raider schedule run nightly --project #{dir} --trigger schedule"

    expect(start(0)).to eq(["ran #{bundle} with #{given}, loaded: nil nil\n", 1])
    expect([calls, runs.lines]).to eq([['check', given], []])
  end

  it 'records a run that could not start when gems are missing, and never reaches bundle exec' do
    save
    output, status = start(1)

    expect([status, calls]).to eq([2, ['check']])
    expect(output).to eq("bundle check says\nSchedule nightly could not start: some gems are not installed. Run bundle install in the project.\n")
    expect(runs.lines.map { |line| line.except('run_id', 'started_at', 'finished_at') })
      .to eq([{ 'status' => 'setup_error', 'counts' => { 'total' => 0, 'passed' => 0, 'failed' => 0, 'skipped' => 0 },
                'trigger' => 'schedule', 'results_dir' => 'raider-results', 'reason' => 'gems_missing' }])
    expect(runs.last).to include('run_id' => /\A[0-9a-f]{16}\z/, 'started_at' => /\A\d{4}-.*Z\z/, 'finished_at' => /\A\d{4}-.*Z\z/)
  end

  it 'records another failed check without calling it missing gems' do
    save

    expect(start(4)).to eq(["bundle check says\nSchedule nightly could not start: bundle check failed.\n", 2])
    expect(runs.last).to include('status' => 'setup_error')
    expect(runs.last).not_to have_key('reason')
  end

  it 'records nothing for a schedule that schedules.yml does not have, as raider would' do
    expect(start(1).last).to eq(2)
    expect(runs.lines).to eq([])
  end

  it 'replaces an older script, readable only by the user' do
    path = project.path(described_class::PATH)
    File.write(path, 'old')
    described_class.install(project)

    expect([File.read(path), File.stat(path).mode & 0o777]).to eq([described_class.text, 0o600])
    expect(Dir.children(File.dirname(path))).to eq(['start.rb'])
  end

  # Task Scheduler can't set variables: ruby.exe does, then loads the script and, on Windows, bundle
  it 'does the same behind the prelude of a Windows task that carries Bundler settings' do
    save
    prelude = RubyRaider::Schedules::Os::TaskScheduler::PRELUDE
    File.write(File.join(dir, 'check.status'), '1')
    argv = [schedule.ruby, '-e', prelude, '--', '1', 'BUNDLE_PATH=x', described_class::PATH, bundle, *schedule.argv.drop(3)]
    output, process = Bundler.with_unbundled_env { Open3.capture2e(*argv, chdir: dir) }

    expect([process.exitstatus, calls, runs.last&.fetch('reason')]).to eq([2, ['check'], 'gems_missing']), output
  end

  it 'loads bundle in the same process on Windows' do
    save
    File.write(File.join(dir, 'check.status'), '0')
    argv = [schedule.ruby, '-e', 'def Gem.win_platform? = true; $0 = ARGV.shift; load($0)', described_class::PATH, bundle, *schedule.argv.drop(3)]
    output, process = Bundler.with_unbundled_env { Open3.capture2e(*argv, chdir: dir) }

    expect([process.exitstatus, calls.size]).to eq([1, 2]), output
    expect(output).to eq("ran #{bundle} with exec raider schedule run nightly --project #{dir} --trigger schedule, loaded: nil nil\n")
  end

  # The project's own auto_install outranks the environment, so only the check keeps bundle exec from installing
  it 'installs nothing with the real Bundler and auto_install on' do
    save
    offline_project
    output, status = Bundler.with_unbundled_env { Open3.capture2e(isolated, *schedule.argv, chdir: dir) }

    expect([status.exitstatus, runs.last&.fetch('reason'), Dir.exist?(File.join(dir, 'gems/gems'))]).to eq([2, 'gems_missing', false]), output

    # The same project without the check: what the entry did before
    Bundler.with_unbundled_env { Open3.capture2e(isolated, *schedule.argv.values_at(0, 2..), chdir: dir) }
    expect(Dir.children(File.join(dir, 'gems/gems'))).to eq(['ruby_raider-9.9'])
  end

  def isolated = { 'GEM_HOME' => File.join(dir, 'gems'), 'GEM_PATH' => File.join(dir, 'gems') }

  # A project whose one gem is not installed but sits in vendor/cache, so Bundler can install it offline
  def offline_project
    FileUtils.mkdir_p(%w[bin vendor/cache .bundle].map { |part| File.join(dir, part) })
    File.write(File.join(dir, 'bin/raider'), "puts 'raider ran'\n")
    spec = Gem::Specification.new('ruby_raider', '9.9') do |gem|
      gem.summary = gem.author = 'stand-in'
      gem.files = ['bin/raider']
      gem.bindir = 'bin'
      gem.executables = ['raider']
    end
    Dir.chdir(dir) { Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new) { Gem::Package.build(spec, true, false, 'vendor/cache/ruby_raider-9.9.gem') } }
    File.write(File.join(dir, '.bundle/config'), "---\nBUNDLE_AUTO_INSTALL: \"true\"\n")
    File.write(File.join(dir, 'Gemfile'), "source 'https://rubygems.org'\ngem 'ruby_raider'\n")
    File.write(File.join(dir, 'Gemfile.lock'), <<~LOCK)
      GEM
        remote: https://rubygems.org/
        specs:
          ruby_raider (9.9)

      PLATFORMS
        ruby

      DEPENDENCIES
        ruby_raider
    LOCK
  end
end

RSpec.describe RubyRaider::Schedules::StartRefusal do
  let(:dir) { File.realpath(Dir.mktmpdir('schedules-refusal')) }
  let(:out) { StringIO.new }
  let(:notifier) do
    Class.new do
      def shown = @shown ||= []
      def notify(*text) = shown << text
    end.new
  end

  after { FileUtils.rm_rf(dir) }

  def refuse(notify)
    project = RubyRaider::Schedules::Project.new(dir)
    RubyRaider::Schedules::ScheduleStore.new(project).save(
      RubyRaider::Schedules::Schedule.build(project: project, name: 'nightly', every: 'day', at: '08:00', notify: notify, host_os: 'darwin')
    )
    described_class.new('nightly', dir, 1, out: out, notifier: notifier).call
  end

  it 'notifies like any scheduled run that could not start, only with notify on' do
    expect([refuse(false), notifier.shown.dup]).to eq([2, []])
    expect([refuse(true), notifier.shown])
      .to eq([2, [['Ruby Raider: nightly failed', 'Could not start: some gems are not installed. Run bundle install in the project.']]])
  end

  it 'still notifies when the run cannot be recorded' do
    FileUtils.mkdir_p(File.join(dir, '.raider/schedules/nightly/runs.jsonl'))

    expect(refuse(true)).to eq(2)
    expect(out.string).to include('Could not record the run: ')
    expect(notifier.shown.size).to eq(1)
  end
end
