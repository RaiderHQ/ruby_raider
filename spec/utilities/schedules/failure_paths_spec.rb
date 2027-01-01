# frozen_string_literal: true

require 'stringio'
require 'tmpdir'
require 'json'
require_relative '../../../lib/utilities/schedules/scheduler'
require_relative '../../../lib/utilities/schedules/run_wrapper'
require_relative '../../../lib/utilities/schedules/legacy'
require_relative '../../../lib/utilities/schedules/start_refusal'

# What each part of `raider schedule` does when the disk, the OS scheduler or a file it reads lets it down
RSpec.describe RubyRaider::Schedules, 'when something fails' do # rubocop:disable RSpec/FilePath, RSpec/DescribeMethod
  let(:dir) { File.realpath(Dir.mktmpdir('schedules-failures')) }
  let(:project) { RubyRaider::Schedules::Project.new(dir) }

  after do
    # Folders a test locked must open again to be removed
    Dir.glob("#{dir}/**/*", File::FNM_DOTMATCH).each { |path| File.chmod(0o700, path) if File.directory?(path) && !File.symlink?(path) }
    FileUtils.rm_rf(dir)
  end

  def write(relative, content = '')
    path = File.join(dir, relative)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
    path
  end

  def lock_away(path, mode = 0o000)
    skip 'root reads and writes everything' if Process.uid.zero?
    File.chmod(mode, path)
  end

  def build(**options)
    described_class::Schedule.build(project: project, name: 'nightly', every: 'day', at: '08:00', host_os: 'darwin', **options)
  end

  def result(status, stderr = '')
    described_class::Os::CommandRunner::Result.new(stdout: '', stderr: stderr, exitstatus: status)
  end

  it 'picks the Linux scheduler for a Linux host' do
    runner = instance_double(described_class::Os::CommandRunner, call: result(0))
    adapter = described_class.adapter(kind: described_class::Kind::TESTS, runner: runner, host_os: 'linux-gnu')

    expect([adapter.class, adapter.label]).to eq([described_class::Os::Linux, 'systemd'])
  end

  describe 'the next run' do
    it 'refuses a minute that no hour has' do
      rule = instance_double(described_class::Schedule, every: 'hour', minute: 99)

      expect { described_class::NextRun.after(rule, Time.now) }.to raise_error(described_class::Error, /No local time with minute 99/)
    end

    it 'refuses a rule with no day to run on' do
      rule = instance_double(described_class::Schedule, every: 'week', days: [], rule_text: 'never')

      expect { described_class::NextRun.after(rule, Time.now) }.to raise_error(described_class::Error, /No run for never/)
    end
  end

  describe 'a command of the operating system' do
    let(:runner) { described_class::Os::CommandRunner.new }

    it 'succeeds when the command ends without reading what it is given' do
      expect(runner.call('true', stdin_data: 'x' * 1_000_000).success?).to be(true)
    end

    it 'reports the time out when the command ended just before it could be killed' do
      allow(Process).to receive(:kill).and_raise(Errno::ESRCH)
      answer = runner.call('sleep', '0.5', timeout: 0.05)

      expect([answer.exitstatus, answer.stderr]).to eq([124, 'sleep took longer than 0.05 s'])
    end
  end

  describe 'the two Linux schedulers' do
    let(:systemd) { instance_double(described_class::Os::Systemd, usable?: true, list_ids: ['a'], present?: false, label: 'systemd') }
    let(:cron) { instance_double(described_class::Os::Cron, usable?: true) }
    let(:linux) { described_class::Os::Linux.new(kind: described_class::Kind::TESTS, systemd: systemd, cron: cron) }

    it 'still lists the timers when the crontab can not be read' do
      allow(cron).to receive(:list_ids).and_raise(described_class::Error, 'no crontab for you')

      expect(linux.list_ids('dev')).to eq(['a'])
    end

    it 'counts a schedule as missing when the crontab can not be asked about it' do
      allow(cron).to receive(:present?).and_raise(described_class::Error, 'no crontab for you')

      expect(linux.present?('dev.rubyraider.schedule.0123456789.nightly')).to be(false)
    end
  end

  describe 'the systemd unit folder' do
    let(:units) { File.join(dir, '.config/systemd/user') }

    def systemd(runner)
      described_class::Os::Systemd.new(kind: described_class::Kind::TESTS, runner: runner, home: dir, config_home: nil)
    end

    it 'says why it can not be listed' do
      FileUtils.mkdir_p(units)
      lock_away(units)

      expect { systemd(nil).list_ids('dev') }.to raise_error(described_class::Error, /Could not read #{units}/)
    end

    it 'names the unit it could not take back after systemd refused it' do
      schedule = build
      refuse = lambda do |*argv, **|
        next result(0) unless argv.include?('enable')

        lock_away(units, 0o500)
        result(1, 'no bus')
      end
      runner = Class.new { define_method(:call) { |*argv, **kw| refuse.call(*argv, **kw) } }.new

      expect { systemd(runner).install(schedule) }
        .to raise_error(described_class::Error, /could not enable .*no bus; also: Could not remove .*\.service/)
    end
  end

  it 'asks for bundle install when Gemfile.lock can not be read' do
    write('Gemfile')
    lock_away(write('Gemfile.lock'))

    expect { project.check_raider_version! }.to raise_error(described_class::Error, /run bundle install first/)
  end

  describe 'the bundle of this Ruby' do
    it 'is refused when RubyGems names none' do
      allow(Gem).to receive(:bin_path).and_return(nil)

      expect { described_class::Schedule.bundle_path }.to raise_error(described_class::Error, /no bundle executable, got nil/)
    end

    it 'is refused when bundler is not installed' do
      allow(Gem).to receive(:bin_path).and_raise(Gem::GemNotFoundException, "can't find gem bundler")

      expect { described_class::Schedule.bundle_path }.to raise_error(described_class::Error, /Bundler not found .*can't find gem bundler/)
    end
  end

  describe 'a schedules.yml entry someone edited' do
    let(:entry) { build(every: 'week', on: 'mon').to_h }

    { 'on' => ['funday', /Invalid on "funday"/], 'ruby' => ['ruby', /Invalid ruby "ruby": use an absolute path/],
      'created_at' => ['', /Invalid created_at ""/] }.each do |key, (value, message)|
      it "is refused for its #{key}" do
        expect { described_class::Schedule.from_h(entry.merge(key => value), project.root) }.to raise_error(described_class::Error, message)
      end
    end
  end

  describe 'the run lock' do
    let(:lock) { described_class::RunLock.new(project) }
    let(:running) { File.join(dir, '.raider/schedules/running.json') }

    def acquire(with = lock) = with.acquire(name: 'nightly', run_id: 'one', started_at: 'now')

    it 'is busy while running.json can not be read' do
      lock_away(write('.raider/schedules/running.json', '{}'))

      expect(acquire).to be(false)
    end

    it 'is taken when a stale running.json disappears while it is being replaced' do
      write('.raider/schedules/running.json', '{}')
      allow(File).to receive(:rename).and_wrap_original do |rename, from, to|
        File.delete(from) if from == running
        rename.call(from, to)
      end

      expect(acquire).to be(true)
      expect(JSON.parse(File.read(running))['run_id']).to eq('one')
    end

    it 'is busy while the process in running.json is one it may not signal' do
      write('.raider/schedules/running.json', '{"pid":4242}')
      allow(Process).to receive(:kill).with(0, 4242).and_raise(Errno::EPERM)

      expect(acquire).to be(false)
    end

    it 'is busy when another run writes running.json first, and leaves that file alone' do
      write('.raider/schedules/running.json', 'theirs')
      allow(File).to receive(:lstat).and_call_original
      allow(File).to receive(:lstat).with(running).and_raise(Errno::ENOENT)

      expect(acquire).to be(false)
      expect(File.read(running)).to eq('theirs')
    end

    it 'frees the lock when running.json is already gone at the end' do
      acquire
      File.delete(running)
      lock.release

      expect(acquire(described_class::RunLock.new(project))).to be(true)
    end

    it 'frees the lock when running.json can not be removed' do
      acquire
      lock_away(File.dirname(running), 0o500)
      lock.release
      File.chmod(0o700, File.dirname(running))

      expect(File).to exist(running)
      expect(acquire(described_class::RunLock.new(project))).to be(true)
    end
  end

  it 'skips a broken line of the run log' do
    write('.raider/schedules/nightly/runs.jsonl', "not json\n{\"status\":\"passed\"}\n")

    expect(described_class::RunLog.new(project, 'nightly').lines).to eq([{ 'status' => 'passed' }])
  end

  describe 'the report of a run' do
    let(:since) { Time.now - 1 }
    let(:attachments) { File.join(dir, 'raider-results/attachments') }
    let(:copy) { File.join(dir, 'last') }

    def report(started_at: Time.now.utc.iso8601)
      write('raider-results/run.json', JSON.generate('run' => { 'started_at' => started_at }, 'results' => [{ 'status' => 'passed' }]))
      described_class::RunReport.load(project, since: since)
    end

    it 'is not taken when its start time is not a time' do
      expect(report(started_at: 'yesterday-ish')).to be_nil
    end

    it 'is copied without an attachment that disappears on the way' do
      gone = write('raider-results/attachments/gone.png', 'a')
      write('raider-results/attachments/kept.png', 'b')
      allow(File).to receive(:open).and_call_original
      allow(File).to receive(:open).with(gone, anything).and_raise(Errno::ENOENT)
      report.copy_to(copy)

      expect(Dir.children("#{copy}/attachments")).to eq(['kept.png'])
    end

    it 'is copied without the attachments when a folder of them can not be read' do
      write('raider-results/attachments/private/shot.png', 'a')
      lock_away("#{attachments}/private")
      report.copy_to(copy)

      expect(Dir.children(copy)).to eq(['run.json'])
    end

    it 'keeps the exit code and the run line when it can not be copied' do
      write('.raider/schedules/schedules.yml', YAML.dump('schedules' => [build.to_h]))
      spawner = lambda do |*|
        report
        [0, false]
      end
      allow_any_instance_of(described_class::RunReport).to receive(:copy_to).and_raise(Errno::ENOSPC)
      err = StringIO.new
      code = described_class::RunWrapper.new(project, out: StringIO.new, err: err, spawner: spawner).run('nightly')
      line = described_class::RunLog.new(project, 'nightly').last

      expect([code, line['status'], line.key?('report_copy')]).to eq([0, 'passed', false])
      expect(err.string).to match(%r{Could not copy the report to \.raider/schedules/nightly/last: No space left})
    end
  end

  describe 'add' do
    let(:adapter) { instance_double(described_class::Os::Launchd, install: true, label: 'launchd') }
    let(:scheduler) { described_class::Scheduler.new(project, adapter: adapter, out: StringIO.new, host_os: 'darwin') }

    before do
      write('Gemfile')
      write('Gemfile.lock', "GEM\n  specs:\n    ruby_raider (#{described_class::Project::OWN_VERSION})\n")
    end

    def add = scheduler.add('nightly', every: 'day', at: '08:00')

    it 'installs nothing when its folder can not be made' do
      write('.raider')

      expect { add }.to raise_error(described_class::Error, %r{Could not make \.raider/schedules/nightly})
      expect(adapter).not_to have_received(:install)
    end

    it 'installs nothing when the start script can not be written' do
      FileUtils.mkdir_p(File.join(dir, '.raider/schedules/start.rb/in_the_way'))

      expect { add }.to raise_error(described_class::Error, %r{Could not write \.raider/schedules/start\.rb})
      expect(adapter).not_to have_received(:install)
    end
  end

  it 'does not overwrite a schedules.yml it can not read' do
    lock_away(write('.raider/schedules/schedules.yml', 'schedules: []'))
    store = described_class::ScheduleStore.new(project)

    expect { store.save(build) }.to raise_error(described_class::Error, /is not a schedules file/)
  end

  it 'says a spec file in a folder that can not be read can not be read' do
    write('spec/locked/a_spec.rb')
    lock_away(File.join(dir, 'spec/locked'))

    expect { described_class::Selection.parse(files: ['spec/locked/a_spec.rb'], tag: nil, root: project.root) }
      .to raise_error(described_class::Error, %r{spec/locked/a_spec\.rb can't be read})
  end

  it 'still counts a run as stopped when rspec ended before the signal could be passed on' do
    ended = Process.spawn('true')
    Process.wait(ended)
    state = { pid: ended, stopped: false, interrupted: false }

    expect { described_class::Spawn.stop(state, 'TERM', true) }.not_to raise_error
    expect(state[:stopped]).to be(true)
  end

  describe 'a run that could not check its gems' do
    def refuse(status, out) = described_class::StartRefusal.new('nightly', dir, status, out: out).call

    it 'points at the scheduler log when the check itself failed' do
      out = StringIO.new
      write('.raider/schedules/schedules.yml', YAML.dump('schedules' => [{ 'name' => 'nightly' }]))
      allow(Gem).to receive(:win_platform?).and_return(false)

      expect(refuse(1, out)).to eq(2)
      expect(out.string).to include('could not be checked, see .raider/schedules/nightly/scheduler.log')
      expect(described_class::RunLog.new(project, 'nightly').last).not_to have_key('reason')
    end

    it 'records nothing without a schedules.yml' do
      expect(refuse(75, StringIO.new)).to eq(2)
      expect(Dir.children(dir)).to eq([])
    end
  end

  describe 'the 4.1 cleanup' do
    let(:os_id) { described_class::Legacy::OldRule.os_id_for(project.root, 'old') }
    let(:adapter) { instance_double(described_class::Os::Launchd, remove: true, list_ids: []) }
    let(:yml) { write('.raider/flows/schedules.yml', YAML.dump('schedules' => [{ 'name' => 'old', 'os_id' => os_id }])) }

    it 'still returns the notice when stderr is closed' do
      yml
      err = StringIO.new
      err.close

      expect(described_class::Legacy.new(project, adapter: adapter, err: err).cleanup).to start_with('Removed 1 schedule')
    end

    it 'keeps a schedules.yml it may not delete and still removes the entry' do
      lock_away(File.dirname(yml), 0o500)

      expect(described_class::Legacy.new(project, adapter: adapter, err: StringIO.new).cleanup).to include('(old)')
      expect(adapter).to have_received(:remove).with(os_id)
      expect(File).to exist(yml)
    end
  end
end
