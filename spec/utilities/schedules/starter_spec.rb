# frozen_string_literal: true

require 'bundler'
require 'json'
require 'open3'
require 'rbconfig'
require 'rubygems/installer'
require 'rubygems/package'
require 'socket'
require 'stringio'
require 'tmpdir'
require_relative '../../../lib/utilities/schedules/os/task_scheduler'
require_relative '../../../lib/utilities/schedules/run_log'
require_relative '../../../lib/utilities/schedules/schedule'
require_relative '../../../lib/utilities/schedules/schedule_store'
require_relative '../../../lib/utilities/schedules/start_refusal'
require_relative '../../../lib/utilities/schedules/starter'

# What the OS entry runs first, as its own process: the OS scheduler is never touched
# rubocop:disable RSpec/MultipleMemoizedHelpers
RSpec.describe RubyRaider::Schedules::Starter do
  let(:dir) { File.realpath(Dir.mktmpdir('schedules-starter')) }
  let(:project) { RubyRaider::Schedules::Project.new(dir) }
  let(:schedule) do
    RubyRaider::Schedules::Schedule.build(project: project, name: 'nightly', every: 'day', at: '08:00', host_os: 'darwin')
  end
  let(:runs) { RubyRaider::Schedules::RunLog.new(project, 'nightly') }
  # A Bundler of its own: its definition answers with what check.status names, its executable prints what it was given
  let(:bundle) do
    FileUtils.mkdir_p(%w[bundler/exe bundler/lib].map { |part| File.join(dir, part) })
    File.write(File.join(dir, 'bundler/lib/bundler.rb'), <<~RUBY)
      module Bundler
        GemNotFound = Class.new(StandardError)
        GitError = Class.new(StandardError)
        SolveFailure = Class.new(StandardError)
        def self.settings = {}
        def self.frozen_bundle? = false
        def self.definition = self
        def self.validate_runtime! = answer == 'wrong ruby' && raise('wrong ruby')
        def self.specs = { 'gem' => GemNotFound, 'git' => GitError, 'broken' => RuntimeError }.each { |key, error| raise error, 'bundler says' if key == answer }
        def self.answer = File.read(File.join(#{dir.inspect}, 'check.status'))
      end
    RUBY
    File.join(dir, 'bundler/exe/bundle').tap do |file|
      File.write(file, <<~'RUBY')
        puts "ran #{$0} with #{ARGV.join(' ')}, auto_install #{ENV['BUNDLE_AUTO_INSTALL']}, " \
             "loaded: #{[defined?(Bundler), defined?(JSON), defined?(RubyRaider)].inspect}"
        exit 1
      RUBY
    end
  end
  let(:handed_over) do
    "ran #{bundle} with exec raider schedule run nightly --project #{dir} --trigger schedule, auto_install false, loaded: [nil, nil, nil]\n"
  end

  before { described_class.install(project) }

  after { FileUtils.rm_rf(dir) }

  # The entry's own command with the stand-in for bundle: [output, exit status]
  def start(answer, *before)
    File.write(File.join(dir, 'check.status'), answer)
    argv = [schedule.ruby, *before, described_class::PATH, bundle, *schedule.argv.drop(3)]
    output, process = Bundler.with_unbundled_env { Open3.capture2e(*argv, chdir: dir) }
    [output, process.exitstatus]
  end

  def save = RubyRaider::Schedules::ScheduleStore.new(project).save(schedule)

  it 'hands over to bundle exec when the gems are there, with nothing loaded that could clash with the project' do
    save

    expect(start('ok')).to eq([handed_over, 1])
    expect(runs.lines).to eq([])
  end

  it 'records a run that could not start when gems are missing, and never reaches bundle exec' do
    save

    %w[gem git].each do |kind|
      expect(start(kind))
        .to eq(["bundler says\nSchedule nightly could not start: some gems are not installed. Run bundle install in the project.\n", 2])
    end
    expect(runs.lines.map { |line| line.except('run_id', 'started_at', 'finished_at') })
      .to eq([{ 'status' => 'setup_error', 'counts' => { 'total' => 0, 'passed' => 0, 'failed' => 0, 'skipped' => 0 },
                'trigger' => 'schedule', 'results_dir' => 'raider-results', 'reason' => 'gems_missing' }] * 2)
    expect(runs.last).to include('run_id' => /\A[0-9a-f]{16}\z/, 'started_at' => /\A\d{4}-.*Z\z/, 'finished_at' => /\A\d{4}-.*Z\z/)
  end

  it 'records another failure without calling it missing gems, and says where the details are' do
    save
    outputs = ['broken', 'wrong ruby'].map { |answer| start(answer) }
    FileUtils.rm_f(File.join(dir, 'bundler/exe/bundle'))
    outputs << start('ok')

    expect(outputs.map(&:last)).to eq([2, 2, 2])
    expect(outputs.map(&:first)).to match([/bundler says/, /wrong ruby/, %r{exe/bundle not found}])
    expect(outputs.map(&:first)).to all(end_with("could not start: the project's gems could not be checked, see .raider/schedules/nightly/scheduler.log\n"))
    expect(runs.lines.map { |line| line.slice('status', 'reason') }).to eq([{ 'status' => 'setup_error' }] * 3)
  end

  it 'records nothing for a schedule that schedules.yml does not have, as raider would' do
    expect(start('gem').last).to eq(2)
    expect(runs.lines).to eq([])
  end

  it 'replaces an older script, readable only by the user' do
    path = project.path(described_class::PATH)
    File.write(path, 'old')
    described_class.install(project)

    expect([File.read(path), File.stat(path).mode & 0o777]).to eq([described_class.text, 0o600])
    expect(Dir.children(File.dirname(path))).to eq(['start.rb'])
  end

  # Task Scheduler can't set variables: ruby.exe does, then loads the script
  it 'does the same behind the prelude of a Windows task that carries Bundler settings' do
    save
    prelude = ['-e', RubyRaider::Schedules::Os::TaskScheduler::PRELUDE, '--', '1', 'BUNDLE_PATH=x']

    expect([start('gem', *prelude).last, runs.last&.fetch('reason'), start('ok', *prelude)]).to eq([2, 'gems_missing', [handed_over, 1]])
  end

  it 'loads bundle in the same process on Windows' do
    expect(start('ok', '-e', 'def Gem.win_platform? = true; $0 = ARGV.shift; load($0)')).to eq([handed_over, 1])
  end

  # The real Bundler, with every gem source a local server that counts who asks, and auto_install on, which
  # outranks the environment from the project's own config
  describe 'with the real Bundler' do
    let(:asked) { [] }
    let(:server) { TCPServer.new('127.0.0.1', 0) }
    let(:source) { "http://127.0.0.1:#{server.addr[1]}" }
    let(:env) { { 'HOME' => dir, 'GEM_HOME' => File.join(dir, 'gems'), 'GEM_PATH' => File.join(dir, 'gems') } }
    let!(:listener) do
      Thread.new do
        loop do
          client = server.accept
          asked << client.gets
          client.close
        end
      rescue IOError, Errno::EBADF
        nil
      end
    end

    before do
      save
      FileUtils.mkdir_p(%w[bin vendor/cache .bundle gems].map { |part| File.join(dir, part) })
      File.write(File.join(dir, 'bin/raider'), "puts 'raider ran'\n")
      File.write(File.join(dir, '.bundle/config'), "---\nBUNDLE_AUTO_INSTALL: \"true\"\n")
      File.write(File.join(dir, 'Gemfile'), "source '#{source}'\ngem 'ruby_raider'\n")
      File.write(File.join(dir, 'Gemfile.lock'), <<~LOCK)
        GEM
          remote: #{source}/
          specs:
            ruby_raider (9.9)

        PLATFORMS
          ruby

        DEPENDENCIES
          ruby_raider
      LOCK
    end

    after do
      server.close
      listener.join
    end

    def gemspec(name, needs = nil)
      Gem::Specification.new(name, '9.9') do |gem|
        gem.add_dependency(needs) if needs
        gem.summary = gem.author = 'stand-in'
        gem.files = ['bin/raider']
        gem.bindir = 'bin'
        gem.executables = ['raider'] if name == 'ruby_raider'
      end
    end

    def package(name, needs = nil)
      file = File.join(dir, "vendor/cache/#{name}-9.9.gem")
      Dir.chdir(dir) { Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new) { Gem::Package.build(gemspec(name, needs), true, false, file) } }
      file
    end

    def install(name, needs = nil) = Gem::Installer.at(package(name, needs), install_dir: env['GEM_HOME'], ignore_dependencies: true, wrappers: true, document: []).install

    def entry(argv = schedule.argv)
      output, process = Bundler.with_unbundled_env { Open3.capture2e(env, *argv, chdir: dir) }
      [output, process.exitstatus]
    end

    # Every file with its content, but the schedule's own log
    def files
      Dir.glob('**/*', File::FNM_DOTMATCH, base: dir).reject { |file| file.start_with?('.raider/schedules/nightly') }.to_h do |file|
        path = File.join(dir, file)
        [file, File.file?(path) ? File.binread(path) : nil]
      end
    end

    it 'installs nothing where bundle exec would' do
      package('ruby_raider')
      before = files

      expect([entry.last, runs.last&.fetch('reason'), files == before, asked]).to eq([2, 'gems_missing', true, []])

      # The same project without the check, as entries ran before: Bundler 4 installs it, 2 asks the source first
      entry(schedule.argv.values_at(0, 2..))
      expect(asked.any? || Dir.exist?(File.join(dir, 'gems/gems/ruby_raider-9.9'))).to be(true)
    end

    # A git gem in the Gemfile that the lock lacks
    def add_git_gem
      repo = File.join(dir, 'repo')
      FileUtils.mkdir_p(repo)
      File.write(File.join(repo, 'extra.gemspec'), "Gem::Specification.new('extra', '9.9') { |gem| gem.summary = gem.author = 'stand-in' }\n")
      git = ['git', '-C', repo, '-c', 'user.name=x', '-c', 'user.email=x@example.com', '-c', 'commit.gpgsign=false']
      [%w[init -q], %w[add .], %w[commit -qm x]].each { |args| system(*git, *args, exception: true) }
      File.write(File.join(dir, 'Gemfile'), "gem 'extra', git: 'file://#{repo}'\n", mode: 'a')
    end

    def freeze_bundle = File.write(File.join(dir, '.bundle/config'), "BUNDLE_FROZEN: \"true\"\n", mode: 'a')

    it 'clones nothing and keeps the lock when the Gemfile has a git gem that the lock lacks' do
      install('ruby_raider')
      add_git_gem
      before = files

      expect([entry.last, runs.last&.fetch('reason'), files == before, asked]).to eq([2, 'gems_missing', true, []])
    end

    # Bundler looks online for what a frozen project's lock lacks
    it 'clones nothing in a frozen project either, whose lock has to be updated first' do
      install('ruby_raider')
      add_git_gem
      freeze_bundle
      before = files

      expect([entry, files == before, asked]).to match([[/frozen.*could not be checked/m, 2], true, []])
      expect(runs.last).to include('status' => 'setup_error')
      expect(runs.last).not_to have_key('reason')
    end

    it 'starts the run of a frozen project whose lock is up to date' do
      install('ruby_raider')
      freeze_bundle

      expect(entry).to match([/raider ran\n\z/, 0])
    end

    it 'starts the run when the Gemfile is ahead of the lock and its gems are installed' do
      %w[ruby_raider extra].each { |name| install(name) }
      File.write(File.join(dir, 'Gemfile'), "gem 'extra', '>= 9'\n", mode: 'a')

      expect(entry).to match([/raider ran\n\z/, 0])
      expect([runs.lines, asked]).to eq([[], []])
    end

    it 'calls a gem that an installed one needs missing, also without a lock' do
      install('ruby_raider', 'inner')
      FileUtils.rm(File.join(dir, 'Gemfile.lock'))
      before = files

      expect([entry.last, runs.last&.fetch('reason'), files == before, asked]).to eq([2, 'gems_missing', true, []])
    end

    it "checks the Gemfile that the project's Bundler config names, as bundle exec uses that one" do
      install('ruby_raider')
      FileUtils.mkdir_p(File.join(dir, 'other'))
      File.write(File.join(dir, '.bundle/config'), "---\nBUNDLE_GEMFILE: \"other/Gemfile\"\n")
      FileUtils.cp(%w[Gemfile Gemfile.lock].map { |file| File.join(dir, file) }, File.join(dir, 'other'))
      File.write(File.join(dir, 'Gemfile'), "gem 'extra'\n", mode: 'a')
      expect(entry).to match([/raider ran\n\z/, 0])

      FileUtils.mv(File.join(dir, 'Gemfile'), File.join(dir, 'other/Gemfile'))
      expect([entry.last, runs.last&.fetch('reason')]).to eq([2, 'gems_missing'])
    end

    it 'refuses a project for another Ruby, which bundle exec would refuse without a record' do
      install('ruby_raider')
      File.write(File.join(dir, 'Gemfile'), "ruby '2.0.0'\n", mode: 'a')

      expect(entry).to match([/Your Ruby version is/, 2])
      expect(runs.last).to include('status' => 'setup_error')
    end
  end
end
# rubocop:enable RSpec/MultipleMemoizedHelpers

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
    described_class.new('nightly', dir, described_class::MISSING, out: out, notifier: notifier).call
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
