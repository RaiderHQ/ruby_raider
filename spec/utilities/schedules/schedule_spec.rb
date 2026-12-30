# frozen_string_literal: true

require 'tmpdir'
require 'digest'
require_relative '../../../lib/utilities/schedules/schedule'

RSpec.describe RubyRaider::Schedules::Schedule do # rubocop:disable RSpec/FilePath
  let(:dir) { File.realpath(Dir.mktmpdir('schedules-schedule')) }
  let(:project) { RubyRaider::Schedules::Project.new(dir) }
  let(:now) { Time.utc(2026, 11, 9, 10, 0, 0) }
  let(:mac) { 'darwin24' }

  before do
    FileUtils.mkdir_p(File.join(dir, 'spec'))
    File.write(File.join(dir, 'spec/a_spec.rb'), '')
    # Hermetic: the BUNDLE_* this spec runs with never reach the entry; a spec passes its own
    allow(described_class).to receive(:captured_bundle_env).and_return({})
  end

  after { FileUtils.rm_rf(dir) }

  def build(**options)
    described_class.build(project: project, name: 'nightly', every: 'day', at: '08:00', now: now, host_os: mac, **options)
  end

  def error_for(**options)
    build(**options)
    nil
  rescue RubyRaider::Schedules::Error => e
    e.message
  end

  def files(*names) = RubyRaider::Schedules::Selection.parse(files: names, tag: nil, root: dir, host_os: mac)

  it 'keeps every field of the entry, with all tests by default' do
    schedule = build(every: 'week', on: 'tue', retries: 2, notify: true, show_browser: true)
    hash = schedule.to_h

    expect(hash.keys).to eq(%w[name every at on retries notify show_browser selection os_id ruby bundle gem_env starter created_at])
    expect(hash.slice('name', 'every', 'at', 'on', 'retries', 'notify', 'show_browser', 'selection', 'created_at'))
      .to eq({ 'name' => 'nightly', 'every' => 'week', 'at' => '08:00', 'on' => 'tue', 'retries' => 2, 'notify' => true,
               'show_browser' => true, 'selection' => { 'kind' => 'all' }, 'created_at' => '2026-11-09T10:00:00Z' })
  end

  it 'names the os_id after the project and the name' do
    expect(build.os_id).to eq("dev.rubyraider.schedule.#{Digest::SHA256.hexdigest(dir)[0, 10]}.nightly")
  end

  it 'runs raider schedule run NAME, behind the check of the gems, and nothing else from the OS entry' do
    schedule = build(retries: 3, notify: true, show_browser: true, selection: files('spec/a_spec.rb'))

    expect(schedule.argv).to eq([schedule.ruby, '.raider/schedules/start.rb', schedule.bundle,
                                 'exec', 'raider', 'schedule', 'run', 'nightly', '--project', dir, '--trigger', 'schedule'])
  end

  it 'logs the scheduler output under .raider/schedules and keeps the 4.1 env' do
    schedule = build

    expect([schedule.log_path, schedule.env.keys.first(2), schedule.working_directory])
      .to eq([File.join(dir, '.raider/schedules/nightly/scheduler.log'), %w[PATH LANG], dir])
  end

  it 'refuses show_browser on Linux and nowhere else' do
    expect([error_for(show_browser: true, host_os: 'x86_64-linux-gnu'), error_for(show_browser: false, host_os: 'x86_64-linux-gnu'),
            error_for(show_browser: true, host_os: 'mingw32')])
      .to eq(["Show the browser isn't available for scheduled runs on Linux", nil, nil])
  end

  it 'refuses a bad name, show_browser or selection' do
    errors = [error_for(name: 'Nightly'), error_for(name: 'a' * 61), error_for(show_browser: 'yes'), error_for(selection: { 'kind' => 'all' })]

    expect(errors).to eq(['Invalid schedule name "Nightly": use 1 to 60 of a-z, 0-9 and _', "Invalid schedule name \"#{'a' * 61}\": use 1 to 60 of a-z, 0-9 and _",
                          'Invalid show_browser "yes": use true or false', 'Invalid selection: use a Selection'])
  end

  it 'shares the rule checks with flow schedules' do
    expect([error_for(every: 'month'), error_for(at: '8:00'), error_for(retries: 4), error_for(notify: 'yes')])
      .to eq(['Invalid every "month": use hour, day, weekday or week', 'Invalid at "8:00": use HH:MM (24h)',
              'Invalid retries 4: use 0 to 3', 'Invalid notify "yes": use true or false'])
  end

  describe 'Bundler settings' do
    let(:settings) { { 'BUNDLE_PATH' => 'vendor/my gems', 'BUNDLE_WITHOUT' => 'development:ci' } }

    def with_settings(bundle_env) = described_class.from_h(build.to_h.merge('bundle_env' => bundle_env), dir, host_os: mac)

    def setting_error(value)
      with_settings('BUNDLE_PATH' => value)
      nil
    rescue RubyRaider::Schedules::Error => e
      e.message
    end

    it 'captures only BUNDLE_PATH and BUNDLE_WITHOUT, when set, from the env raider started with' do
      allow(described_class).to receive(:captured_bundle_env).and_call_original
      original = settings.merge('BUNDLE_WITHOUT' => '', 'BUNDLE_GEMFILE' => '/other/Gemfile', 'BUNDLE_APP_CONFIG' => '/cfg', 'BUNDLE_FROZEN' => 'true', 'PATH' => '/bin')
      allow(Bundler).to receive(:original_env).and_return(original)

      expect(build.bundle_env).to eq(settings.except('BUNDLE_WITHOUT'))
    end

    it 'sets them in the OS entry env after the rest' do
      allow(described_class).to receive(:captured_bundle_env).and_return(settings)

      expect(build.env.to_a.last(2)).to eq(settings.to_a)
    end

    it 'keeps them in the entry, after gem_env, and reads them back' do
      allow(described_class).to receive(:captured_bundle_env).and_return(settings)
      schedule = build

      expect(schedule.to_h.keys.last(4)).to eq(%w[gem_env bundle_env starter created_at])
      expect(described_class.from_h(schedule.to_h, dir, host_os: mac).bundle_env).to eq(settings)
    end

    it 'writes no bundle_env key when none was captured, and reads an entry without one as none' do
      expect(build.to_h).not_to have_key('bundle_env')
      expect([build.env.keys, described_class.from_h(build.to_h, dir, host_os: mac).bundle_env]).to eq([%w[PATH LANG], {}])
    end

    it 'refuses a variable that is not on the list, BUNDLE_APP_CONFIG and BUNDLE_GEMFILE included' do
      [{ 'BUNDLE_GEMFILE' => '/other/Gemfile' }, { 'BUNDLE_APP_CONFIG' => '/shared/cfg' }, settings.merge('BUNDLE_APP_CONFIG' => '../cfg')].each do |bundle_env|
        expect { with_settings(bundle_env) }.to raise_error(RubyRaider::Schedules::Error, 'Invalid bundle_env: use a mapping of BUNDLE_PATH, BUNDLE_WITHOUT')
      end
    end

    it 'keeps a relative BUNDLE_PATH as it was, which Bundler resolves against the project, wherever it runs from' do
      allow(described_class).to receive(:captured_bundle_env).and_return('BUNDLE_PATH' => 'vendor/my gems')
      schedule = build
      File.write(File.join(dir, 'Gemfile'), '')
      FileUtils.mkdir_p(File.join(dir, 'spec/deep'))
      script = 'require "bundler"; print Bundler.bundle_path.to_s'
      # The scheduled run: the OS entry env, the project's Gemfile pinned, from the project and from a folder inside it
      env = schedule.env.merge('BUNDLE_GEMFILE' => File.join(dir, 'Gemfile'), 'RUBYOPT' => nil, 'RUBYLIB' => nil, 'GEM_HOME' => nil, 'GEM_PATH' => nil)
      paths = [dir, File.join(dir, 'spec/deep')].map do |chdir|
        Bundler.with_unbundled_env { IO.popen(env.merge('PATH' => ENV.fetch('PATH')), [RbConfig.ruby, '-e', script], chdir: chdir, &:read) }
      end

      expect(schedule.bundle_env).to eq('BUNDLE_PATH' => 'vendor/my gems')
      expect(paths.uniq.size).to eq(1)
      expect(paths.first).to start_with(File.join(dir, 'vendor/my gems/'))
    end

    it 'refuses a value with a newline, NUL or other control character, naming the variable and what to do' do
      expect(setting_error("a\nb")).to eq('Can not schedule with BUNDLE_PATH="a\\nb": a scheduled run can only carry a non-empty value ' \
                                          "with no newline, line separator or other control character. Set BUNDLE_PATH in the project's .bundle/config instead, or fix it and try again")
      expect(["a\0b", "a\tb", "a\rb", "\e[2J", "a\u2028b", "a\u2029b", "a\u0085b"].map { |value| setting_error(value) }).to all(start_with('Can not schedule with BUNDLE_PATH='))
    end

    it 'refuses an empty, non-text or badly encoded value' do
      expect(['', 1, nil, "\xFF".b.force_encoding('UTF-8')].map { |value| setting_error(value) }).to all(start_with('Can not schedule with BUNDLE_PATH='))
    end
  end

  describe '.from_h' do
    it 'reads back what to_h wrote' do
      schedule = build(selection: files('spec/a_spec.rb'), show_browser: true)

      expect(described_class.from_h(schedule.to_h, dir, host_os: mac).to_h).to eq(schedule.to_h)
    end

    it 'loads an entry whose spec file is gone' do
      hash = build(selection: files('spec/a_spec.rb')).to_h
      File.delete(File.join(dir, 'spec/a_spec.rb'))

      expect(described_class.from_h(hash, dir, host_os: mac).selection.missing_file(dir)).to eq('spec/a_spec.rb')
    end

    it 'treats an entry without show_browser as off' do
      expect(described_class.from_h(build.to_h.except('show_browser'), dir, host_os: mac).show_browser).to be(false)
    end

    it 'refuses an entry from another project, a flow entry, a broken selection or a non-mapping' do
      other = File.realpath(Dir.mktmpdir('schedules-other'))
      flow = build.to_h.merge('os_id' => build.os_id.sub('.schedule.', '.flow.'))
      entries = [[build.to_h, other], [flow, dir], [build.to_h.merge('selection' => { 'kind' => 'tag', 'tag' => 'a;b' }), dir],
                 [build.to_h.except('selection'), dir], ['nightly', dir]]
      errors = entries.map do |hash, root|
        described_class.from_h(hash, root, host_os: mac)
        nil
      rescue RubyRaider::Schedules::Error => e
        e.message
      end

      expect(errors).to all(be_a(String))
    ensure
      FileUtils.rm_rf(other)
    end
  end

  it 'is frozen' do
    schedule = build(selection: files('spec/a_spec.rb'))

    expect([schedule, schedule.selection, schedule.name]).to all(be_frozen)
  end
end
