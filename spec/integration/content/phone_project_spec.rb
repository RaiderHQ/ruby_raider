# frozen_string_literal: true

require 'json'
require 'open3'
require 'rbconfig'
require 'selenium-webdriver'
require 'tmpdir'
require 'yaml'
require_relative 'content_helper'

# Which phone and which app a generated project uses, run from the generated helpers without Appium
describe 'Generated phone project' do
  around do |example|
    names = %w[APP_PATH RAIDER_PLATFORM RAIDER_UDID TEST_ENV]
    before = ENV.to_h.slice(*names)
    names.each { |name| ENV.delete(name) }
    example.run
  ensure
    names.each { |name| ENV[name] = before[name] }
  end

  def load_helper(project, file, name)
    source = read_generated(project, "helpers/#{file}").lines.grep_v(/\Arequire/).join
    Module.new.tap { |sandbox| sandbox.module_eval(source, file) }.const_get(name)
  end

  # What the project sends to Appium, and the platform its videos are recorded for
  def session(project, env = {})
    ENV.update(env)
    driver_helper = load_helper(project, 'driver_helper.rb', :DriverHelper)
    video_helper = load_helper(project, 'video_helper.rb', :VideoHelper)
    Dir.chdir(project) do
      caps = Object.new.extend(driver_helper).send(:parsed_caps)
      { platform: caps['platformName'], app: caps['appium:options']['app'], video: video_helper.platform }
    end
  end

  # The device part of what the project sends to Appium
  def device(project, env = {})
    ENV.update(env)
    driver_helper = load_helper(project, 'driver_helper.rb', :DriverHelper)
    Dir.chdir(project) { Object.new.extend(driver_helper).send(:parsed_caps) }['appium:options'].slice('udid', 'deviceName', 'platformVersion')
  end

  def test_jobs(automation)
    YAML.safe_load(read_generated("#{FrameworkIndex::RSPEC}_#{automation}", '.github/workflows/appium_pipeline.yml'))['jobs'].slice('ios-tests', 'android-tests')
  end

  def local_app(project, app) = File.join(File.expand_path(project), app)

  apps = { 'ios' => 'RaiderTestApp.app', 'android' => 'app-release.apk' }
  platform_names = { 'ios' => 'iOS', 'android' => 'Android' }

  apps.each do |platform, app|
    context "with rspec and #{platform}" do
      let(:name) { "#{FrameworkIndex::RSPEC}_#{platform}" }

      it 'uses the app in capabilities.yml, from the project folder, also with an empty APP_PATH' do
        expected = { platform: platform_names[platform], app: local_app(name, app), video: platform }

        expect([session(name), session(name, 'APP_PATH' => '')]).to eq([expected, expected])
      end

      it 'uses the app in APP_PATH when it is set, and leaves the platform alone' do
        other = platform == 'ios' ? 'android' : 'ios'

        expect(session(name, 'APP_PATH' => '/ci/apps/My.app', 'RAIDER_PLATFORM' => other))
          .to eq(platform: platform_names[platform], app: '/ci/apps/My.app', video: platform)
        expect(session(name, 'APP_PATH' => 'apps/My.app')[:app]).to eq(local_app(name, 'apps/My.app'))
      end
    end
  end

  context 'with rspec and cross_platform' do
    let(:name) { "#{FrameworkIndex::RSPEC}_#{AutomationIndex::CROSS_PLATFORM}" }

    it 'uses the platform in config.yml, also with empty variables' do
      expected = { platform: 'iOS', app: local_app(name, apps['ios']), video: 'ios' }

      expect([session(name), session(name, 'APP_PATH' => '', 'RAIDER_PLATFORM' => '')]).to eq([expected, expected])
    end

    apps.each do |platform, app|
      it "uses #{platform} for the session and the video when RAIDER_PLATFORM says so" do
        expected = { platform: platform_names[platform], app: local_app(name, app), video: platform }

        expect(session(name, 'RAIDER_PLATFORM' => platform)).to eq(expected)
        expect(session(name, 'RAIDER_PLATFORM' => platform_names[platform])).to eq(expected)
      end
    end

    it 'names a platform that capabilities.yml does not have' do
      expect { session(name, 'RAIDER_PLATFORM' => 'windows') }.to raise_error(KeyError, /windows/)
    end
  end

  %w[ios android cross_platform].each do |automation|
    it "uses the device in capabilities.yml in #{automation}, or the one in RAIDER_UDID whatever its name and version" do
      name = "#{FrameworkIndex::RSPEC}_#{automation}"
      expected = automation == 'android' ? ['Pixel 8 API 34', '14'] : ['iPhone 15', '17.0']

      expect([device(name), device(name, 'RAIDER_UDID' => '')]).to all(eq(%w[deviceName platformVersion].zip(expected).to_h))
      expect(device(name, 'RAIDER_UDID' => 'ABC-1')).to eq('udid' => 'ABC-1')
    end
  end

  # The generated check, with a stand-in for the phone: `apps` are in front one after the other
  describe 'the app in a failure picture' do
    def other_app_later?(automation, udid:, apps:, platform: 'iOS')
      helper = load_helper("#{FrameworkIndex::RSPEC}_#{automation}", 'driver_helper.rb', :DriverHelper)
      phone = Object.new
      phone.define_singleton_method(:driver) { self }
      # As the session's answer is read, which keeps some names and changes others
      answer = Selenium::WebDriver::Remote::Capabilities.json_create('platformName' => platform, 'udid' => udid)
      phone.define_singleton_method(:capabilities) { answer }
      phone.define_singleton_method(:execute_script) { |*| { 'bundleId' => apps.shift || raise('no answer') } }
      test = Object.new.extend(helper)
      test.define_singleton_method(:driver) { phone }
      test.send(:remember_tested_app)
      test.send(:other_app_open?)
    end

    %w[ios cross_platform].each do |automation|
      it "is only the tested one on a real iPhone in #{automation}" do
        real = '00008140-000A1B2C3D4E5F60'

        expect(other_app_later?(automation, udid: real, apps: %w[shop shop])).to be(false)
        expect(other_app_later?(automation, udid: real, apps: %w[shop mail])).to be(true)
        expect(other_app_later?(automation, udid: real, apps: [])).to be(true)
        # It closed right after it was opened
        expect(other_app_later?(automation, udid: real, apps: %w[com.apple.springboard com.apple.springboard])).to be(true)
      end

      it "is whatever is open on a simulator in #{automation}" do
        simulator = '8A6B8E4C-3D0F-4E57-9B0B-0C1F6B7E2A11'

        expect(other_app_later?(automation, udid: simulator, apps: [])).to be(false)
        expect(other_app_later?(automation, udid: 'R58M123', apps: [], platform: 'Android')).to be(false)
      end
    end
  end

  # The step's own script, run by bash as GitHub does, with a stand-in for xcrun: no simulator is touched
  describe 'the simulator step of the workflow', unless: Gem.win_platform? do
    let(:step) { test_jobs('ios')['ios-tests']['steps'].find { |candidate| candidate['id'] == 'simulator' } }

    def phone(name, udid) = { 'name' => name, 'udid' => udid, 'isAvailable' => true }

    def runtime(os) = "com.apple.CoreSimulator.SimRuntime.#{os}"

    def start(devices)
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, 'devices.json'), JSON.generate('devices' => devices))
        File.write(File.join(dir, 'xcrun'), <<~SH, perm: 0o755)
          #!/bin/sh
          echo "$*" >> '#{dir}/calls'
          [ "$2" = list ] && cat '#{dir}/devices.json'
          exit 0
        SH
        env = { 'PATH' => [dir, File.dirname(RbConfig.ruby), ENV.fetch('PATH')].join(':'), 'GITHUB_OUTPUT' => File.join(dir, 'output') }
        output, status = Open3.capture2e(env, 'bash', '-e', '-c', step['run'])
        { ok: status.success?, output: output, calls: File.readlines(File.join(dir, 'calls'), chomp: true),
          result: File.exist?(env['GITHUB_OUTPUT']) ? File.read(env['GITHUB_OUTPUT']) : nil }
      end
    end

    it 'starts the iPhone 17 with the newest iOS, waits for it and hands on its udid' do
      result = start(runtime('iOS-9-3') => [phone('iPhone 17', 'OLD')], runtime('iOS-26-5') => [phone('iPhone 17 Pro', 'PRO'), phone('iPhone 17', 'NEW')],
                     runtime('iOS-26-4') => [phone('iPhone 17', 'MID')], runtime('watchOS-27-0') => [phone('Apple Watch', 'WATCH')])

      expect(result).to include(ok: true, result: "udid=NEW\n")
      expect(result[:calls]).to eq(['simctl list devices available --json', 'simctl bootstatus NEW -b'])
      expect(result[:output]).to include('iPhone 17 (iOS 26.5)')
    end

    it 'takes another iPhone, with the newest iOS that has one, when there is no iPhone 17' do
      result = start(runtime('iOS-28-0') => [phone('iPad Air', 'PAD')], runtime('iOS-26-5') => [phone('iPhone 16e', 'E')],
                     runtime('iOS-27-1') => [phone('iPad Air', 'PAD2'), phone('iPhone 18', 'EIGHTEEN')])

      expect(result).to include(ok: true, result: "udid=EIGHTEEN\n")
      expect(result[:output]).to include('iPhone 18 (iOS 27.1)')
    end

    it 'fails and says what is there when there is no iPhone' do
      result = start(runtime('iOS-26-5') => [phone('iPad Air', 'PAD')], runtime('watchOS-27-0') => [phone('Apple Watch', 'WATCH')])

      expect(result).to include(ok: false, result: nil, calls: ['simctl list devices available --json'])
      expect(result[:output]).to include('::error::', 'no iPhone simulator', 'iPad Air (iOS 26.5)', 'Apple Watch (watchOS 27.0)')
      expect(start({})[:output]).to include('no iPhone simulator', 'nothing')
    end

    it 'gives the udid to the tests' do
      %w[ios cross_platform].each do |automation|
        tests = test_jobs(automation)['ios-tests']['steps'].find { |candidate| candidate['name'] == 'Run tests' }

        expect(tests['env']['RAIDER_UDID']).to eq('${{ steps.simulator.outputs.udid }}')
      end
    end
  end

  %w[ios android cross_platform].each do |automation|
    it "takes the app from the main branch and ends a job that hangs in #{automation}" do
      test_jobs(automation).each_value do |job|
        download = job['steps'].find { |step| step['uses'].to_s.start_with?('dawidd6/action-download-artifact') }
        simulator = job['steps'].find { |step| step['id'] == 'simulator' }

        expect([job['timeout-minutes'], download['with']['branch']]).to eq([60, 'main'])
        expect(simulator['timeout-minutes']).to eq(10) if simulator
      end
    end
  end

  it 'turns on hardware acceleration before the Android emulator starts' do
    %w[android cross_platform].each do |automation|
      steps = test_jobs(automation)['android-tests']['steps']
      kvm = steps.index { |step| step['name'] == 'Enable KVM' }

      expect(steps[kvm]['run']).to include('/etc/udev/rules.d/99-kvm4all.rules', 'udevadm trigger --name-match=kvm')
      expect(kvm).to be < steps.index { |step| step['uses'].to_s.start_with?('reactivecircus/android-emulator-runner') }
    end
  end

  # The environment of each workflow job, given to the generated helpers
  { 'ios' => %w[ios], 'android' => %w[android], 'cross_platform' => %w[ios android] }.each do |automation, platforms|
    platforms.each do |platform|
      it "runs the #{platform} job of the #{automation} workflow on that phone, with the app the job downloads" do
        name = "#{FrameworkIndex::RSPEC}_#{automation}"
        steps = test_jobs(automation)["#{platform}-tests"]['steps']
        env = steps.find { |step| step.to_s.include?('bundle exec rspec') }['env'].slice('APP_PATH', 'RAIDER_PLATFORM')
        folder = steps.find { |step| step['uses'].to_s.start_with?('dawidd6/action-download-artifact') }['with']['path']

        expect(session(name, env.transform_values { |value| value.sub('${{ github.workspace }}', '/work') }))
          .to eq(platform: platform_names[platform], app: "/work/#{folder}#{apps[platform]}", video: platform)
      end
    end
  end

  %w[ios cross_platform].each do |automation|
    it "leaves the messages of the app on the screen in #{automation}" do
      expect(read_generated("#{FrameworkIndex::RSPEC}_#{automation}", 'config/capabilities.yml')).not_to match(/auto(Dismiss|Accept)Alerts/)
    end
  end

  %w[ios android cross_platform].each do |automation|
    it "documents the variables #{automation} reads" do
      readme = read_generated("#{FrameworkIndex::RSPEC}_#{automation}", 'Readme.md')

      expect(readme).to include('`APP_PATH`', '`RAIDER_UDID`')
      expect(readme.include?('`RAIDER_PLATFORM`')).to be(automation == 'cross_platform')
    end
  end
end
