# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'open3'
require 'rbconfig'
require 'rexml/document'
require 'tmpdir'
require 'yaml'

# A temporary home folder, a temporary project and the fake system, for `raider schedule` run as the real
# command: every process here has HOME pointed at the temporary folder and fake_scheduler_system.rb loaded
# :reek:TooManyInstanceVariables { max_instance_variables: 5 } -- the folders of one sandbox and its environment
class ScheduleSandbox
  ROOT = File.expand_path('../..', __dir__)
  FAKE = File.expand_path('fake_scheduler_system.rb', __dir__)
  VERSION = File.read(File.join(ROOT, 'lib/version')).strip

  # The environment without the user's own Bundler folders, with a temporary home
  def self.home_env(home)
    { 'HOME' => home, 'XDG_CACHE_HOME' => nil, 'XDG_CONFIG_HOME' => nil, 'BUNDLE_USER_HOME' => nil, 'BUNDLE_USER_CONFIG' => nil,
      'BUNDLE_USER_CACHE' => nil }
  end

  def self.unbundled(&) = defined?(Bundler) ? Bundler.with_unbundled_env(&) : yield

  # The gem folders a `raider` of its own needs: those of a plain ruby, after any this test run's bundle has
  # besides them (BUNDLE_PATH, as on a CI runner, or gems in the user's home)
  def self.gem_dirs
    @gem_dirs ||= begin
      out = Dir.mktmpdir('raider-plain') do |home|
        env = home_env(home).merge('GEM_HOME' => nil, 'GEM_PATH' => nil)
        unbundled { Open3.capture2(env, RbConfig.ruby, '-e', 'puts Gem.path').first }
      end
      plain = out.lines(chomp: true)
      specs = defined?(Bundler) ? Bundler.load.specs.to_a : Gem.loaded_specs.values
      own = specs.map(&:base_dir).uniq.select { |dir| File.directory?(File.join(dir, 'specifications')) }
      { plain: plain, extra: own - plain }
    end
  end

  # GEM_PATH stays unset where a plain ruby finds every gem, as on most computers
  def self.gem_env
    extra, plain = gem_dirs.values_at(:extra, :plain)
    { 'GEM_HOME' => nil, 'GEM_PATH' => extra.empty? ? nil : (extra + plain).join(File::PATH_SEPARATOR) }
  end

  # What a command printed and how it exited
  Ran = Struct.new(:out, :err, :code)

  attr_reader :tmp, :home, :system_dir, :project
  attr_accessor :env

  def initialize(project_name = 'project')
    @tmp = File.realpath(Dir.mktmpdir('raider-schedule'))
    @home = make('home')
    @system_dir = make('system')
    @project = make(project_name)
    @env = {}
  end

  def remove = FileUtils.rm_rf(tmp)

  def path(relative) = File.join(project, relative)

  def write(relative, content)
    FileUtils.mkdir_p(File.dirname(path(relative)))
    File.write(path(relative), content)
  end

  def read(relative) = File.read(path(relative), encoding: Encoding::UTF_8)

  # Only what `add` looks at: enough for every command that does not run tests
  def bare_project
    write('Gemfile', "gem 'ruby_raider'\n")
    write('Gemfile.lock', "GEM\n  specs:\n    ruby_raider (#{VERSION})\n")
    self
  end

  # `raider schedule ARGS`, in the project
  def schedule(*args, on: 'darwin25', fail: nil, extra: {}, chdir: project)
    run([RbConfig.ruby, File.join(ROOT, 'bin/raider'), 'schedule', *args.map(&:to_s)], on: on, fail: fail, extra: extra, chdir: chdir)
  end

  def run(argv, on: 'darwin25', fail: nil, extra: {}, chdir: project)
    unbundled do
      out, err, status = Open3.capture3(process_env(on: on, fail: fail).merge(env, extra), *argv, chdir: chdir)
      Ran.new(out, err, status.exitstatus)
    end
  end

  def process_env(on: 'darwin25', fail: nil)
    self.class.gem_env.merge(self.class.home_env(home))
        .merge('SystemRoot' => nil, 'FAKE_SYSTEM' => system_dir, 'FAKE_HOST_OS' => on, 'FAKE_FAIL' => fail,
               'RUBYOPT' => "#{ENV.fetch('RUBYOPT', nil)} -r#{FAKE}".strip)
  end

  def unbundled(&) = self.class.unbundled(&)

  # Every command the system was told, oldest first
  def calls
    file = File.join(system_dir, 'calls.jsonl')
    File.exist?(file) ? File.readlines(file, encoding: Encoding::UTF_8).map { |line| JSON.parse(line) } : []
  end

  def forget_calls = FileUtils.rm_f(File.join(system_dir, 'calls.jsonl'))

  def system_state = JSON.parse(File.read(File.join(system_dir, 'state.json')))

  def system_state=(state)
    File.write(File.join(system_dir, 'state.json'), JSON.generate(state))
  end

  def entries = YAML.safe_load(read('.raider/schedules/schedules.yml'))['schedules']

  def runs(name) = read(".raider/schedules/#{name}/runs.jsonl").lines.map { |line| JSON.parse(line) }

  def plists = Dir.glob(File.join(home, 'Library/LaunchAgents/*.plist'))

  # The LaunchAgent as launchd reads it
  def launch_agent(name)
    file = plists.find { |plist| plist.end_with?(".#{name}.plist") }
    plist_value(REXML::Document.new(File.read(file)).root.elements[1])
  end

  # Runs what the LaunchAgent says, as launchd would: its program, folder, environment and log
  def launch(name, fail: nil)
    agent = launch_agent(name)
    unbundled do
      out, err = agent.values_at('StandardOutPath', 'StandardErrorPath').map { |file| file ? [file, 'a'] : File::NULL }
      err = %i[child out] if err == out
      environment = process_env(fail: fail).merge(env, agent['EnvironmentVariables'])
      pid = Process.spawn(environment, *agent['ProgramArguments'], chdir: agent['WorkingDirectory'], out: out, err: err)
      Process.wait2(pid).last.exitstatus
    end
  end

  private

  def make(name) = File.join(tmp, name).tap { |dir| FileUtils.mkdir_p(dir) }

  def plist_value(element)
    case element.name
    when 'dict' then element.elements.to_a.each_slice(2).to_h { |key, value| [key.text, plist_value(value)] }
    when 'array' then element.elements.to_a.map { |item| plist_value(item) }
    when 'integer' then element.text.to_i
    else element.text.to_s
    end
  end
end

# A project whose tests can really run: its own Gemfile with this checkout of Raider, installed once and
# copied into each sandbox. No browser.
module RunnableProject
  FILES = {
    'Gemfile' => <<~RUBY,
      source 'https://rubygems.org'

      gem 'raider_reporter', '~> 1.0'%<reporter>s
      gem 'rspec'
      gem 'rspec-retry'
      gem 'ruby_raider', path: '#{ScheduleSandbox::ROOT}'
    RUBY
    '.rspec' => "--require spec_helper\n",
    'spec/spec_helper.rb' => <<~RUBY,
      require 'rspec/retry'
      require 'raider_reporter/rspec'

      RSpec.configure do |config|
        config.default_retry_count = ENV.fetch('RETRY_COUNT', 0).to_i
        config.add_formatter(RaiderReporter::RSpec::Formatter)
      end
    RUBY
    'spec/passing_spec.rb' => <<~RUBY,
      RSpec.describe 'passing', :smoke do
        it('adds up') { expect(1 + 1).to eq(2) }
        it('runs without a window') { expect(ENV['HEADLESS']).to eq('true') }
      end
    RUBY
    'spec/failing_spec.rb' => <<~RUBY,
      RSpec.describe 'failing' do
        it 'does not add up' do
          RaiderReporter.attach('note', __FILE__, type: :text)
          expect(1 + 1).to eq(3)
        end
      end
    RUBY
    'spec/flaky_spec.rb' => <<~RUBY,
      RSpec.describe 'flaky' do
        it 'passes on the second try' do
          marker = File.expand_path('../flaky.tried', __dir__)
          next if File.exist?(marker)

          File.write(marker, '')
          raise 'first try'
        end
      end
    RUBY
    # Waits until the test lets it go, or until rspec was told to stop; rspec then skips the second example
    'spec/slow_spec.rb' => <<~RUBY,
      RSpec.describe 'slow', order: :defined do
        root = File.expand_path('..', __dir__)

        it 'waits' do
          File.write("\#{root}/slow.started", '')
          600.times do
            break if RSpec.world.wants_to_quit || File.exist?("\#{root}/slow.release")

            sleep 0.05
          end
        end

        it('goes on') { File.write("\#{root}/slow.went_on", '') }
      end
    RUBY
    # Dies before raider_reporter can write its report
    # The files under crash/ are outside spec/, so only a schedule that names one loads it
    # Every example passes and rspec still fails, as when closing the browser after them raises
    'crash/teardown_spec.rb' => <<~RUBY,
      RSpec.describe 'teardown' do
        after(:context) { raise 'the browser did not close' }

        it('passes') { expect(1).to eq(1) }
      end
    RUBY
    # Stands in for raider_reporter with a Raider server: statuses only a server's quarantine list gives
    'crash/quarantine_spec.rb' => <<~RUBY,
      require 'fileutils'
      require 'json'
      require 'time'

      FileUtils.mkdir_p('raider-results')
      results = %w[passed quarantined pending skipped].map { |status| { status: status } }
      File.write('raider-results/run.json', JSON.generate(run: { started_at: Time.now.utc.iso8601 }, results: results))
      exit!(1)
    RUBY
    # Writes down the environment the scheduled tests get
    'crash/env_spec.rb' => <<~RUBY,
      require 'json'

      RSpec.describe 'env' do
        it 'is written down' do
          keys = %w[GEM_HOME GEM_PATH BUNDLE_WITHOUT BUNDLE_AUTO_INSTALL HEADLESS BUNDLE_GEMFILE RAIDER_SHOW_BROWSER RSPEC_RETRY_RETRY_COUNT]
          File.write('env.json', JSON.generate(keys.to_h { |key| [key, ENV.fetch(key, nil)] }))
        end
      end
    RUBY
    'crash/crash_spec.rb' => "exit!(1)\n"
  }.freeze

  # What the project needs of raider_reporter, for a computer that does not have it (CI installs this
  # repository's gems only, and these tests stay offline)
  STAND_IN = {
    'reporter/raider_reporter.gemspec' => <<~RUBY,
      Gem::Specification.new do |spec|
        spec.name = 'raider_reporter'
        spec.version = '1.0.0'
        spec.summary = 'Stand-in for the tests'
        spec.authors = ['tests']
        spec.files = ['lib/raider_reporter/rspec.rb']
      end
    RUBY
    'reporter/lib/raider_reporter/rspec.rb' => <<~RUBY
      require 'fileutils'
      require 'json'
      require 'time'
      require 'rspec/core'

      module RaiderReporter
        def self.attach(name, path, **)
          FileUtils.mkdir_p('raider-results/attachments')
          FileUtils.cp(path, "raider-results/attachments/\#{name}")
        end

        module RSpec
          class Formatter
            ::RSpec::Core::Formatters.register self, :start, :example_passed, :example_failed, :example_pending, :stop

            def initialize(_output)
              @results = []
            end

            def start(_) = @started = Time.now.utc.iso8601(3)

            def example_passed(_) = @results << { status: 'passed' }

            def example_failed(_) = @results << { status: 'failed' }

            def example_pending(_) = @results << { status: 'pending' }

            def stop(_)
              FileUtils.mkdir_p('raider-results')
              File.write('raider-results/run.json', JSON.generate(run: { started_at: @started }, results: @results))
              File.write('raider-results/index.html', '<html></html>')
            end
          end
        end
      end
    RUBY
  }.freeze

  def self.reporter_installed?
    ScheduleSandbox.gem_dirs.values.flatten.any? { |dir| !Dir.glob("#{dir}/specifications/raider_reporter-1.*.gemspec").empty? }
  end

  def self.template
    @template ||= begin
      dir = File.realpath(Dir.mktmpdir('raider-schedule-template'))
      at_exit { FileUtils.rm_rf(dir) }
      real = reporter_installed?
      files = real ? FILES : FILES.merge(STAND_IN)
      files = files.merge('Gemfile' => format(FILES['Gemfile'], reporter: real ? '' : ", path: 'reporter'"))
      files.each do |relative, content|
        FileUtils.mkdir_p(File.dirname(File.join(dir, relative)))
        File.write(File.join(dir, relative), content)
      end
      install(dir)
      dir
    end
  end

  # Offline, with a home of its own and a gem folder of its own over the installed gems: Bundler writes there
  # what it would otherwise write into the Ruby that runs the tests
  def self.install(dir)
    gems = File.join(dir, '.gems')
    env = ScheduleSandbox.home_env(File.join(dir, '.home'))
                         .merge('GEM_HOME' => gems, 'GEM_PATH' => [gems, *ScheduleSandbox.gem_dirs.values_at(:extra, :plain).flatten].join(File::PATH_SEPARATOR))
    FileUtils.mkdir_p(env['HOME'])
    out, status = ScheduleSandbox.unbundled { Open3.capture2e(env, 'bundle', 'install', '--local', '--quiet', chdir: dir) }
    raise "bundle install of the fixture project failed: #{out}" unless status.success?
  end

  def self.copy_to(sandbox) = FileUtils.cp_r("#{template}/.", sandbox.project)
end
