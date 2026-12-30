# frozen_string_literal: true

require 'yaml'
require_relative 'content_helper'

# Which phone and which app a generated project uses, run from the generated helpers without Appium
describe 'Generated phone project' do
  around do |example|
    names = %w[APP_PATH RAIDER_PLATFORM TEST_ENV]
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

  # The environment of each workflow job, given to the generated helpers
  { 'ios' => %w[ios], 'android' => %w[android], 'cross_platform' => %w[ios android] }.each do |automation, platforms|
    platforms.each do |platform|
      it "runs the #{platform} job of the #{automation} workflow on that phone, with the app the job downloads" do
        name = "#{FrameworkIndex::RSPEC}_#{automation}"
        steps = YAML.safe_load(read_generated(name, '.github/workflows/appium_pipeline.yml'))['jobs']["#{platform}-tests"]['steps']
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

      expect(readme).to include('`APP_PATH`')
      expect(readme.include?('`RAIDER_PLATFORM`')).to be(automation == 'cross_platform')
    end
  end
end
