# frozen_string_literal: true

require 'yaml'
require_relative 'content_helper'

describe 'Config file content' do
  shared_examples 'valid web config' do |project_name|
    subject(:config_content) { read_generated(project_name, 'config/config.yml') }

    let(:config) { YAML.safe_load(config_content, permitted_classes: [Symbol]) }

    it 'has browser key' do
      expect(config).to have_key('browser')
      expect(config['browser']).to eq('chrome')
    end

    it 'has url key' do
      expect(config).to have_key('url')
      expect(config['url']).to include('http')
    end

    it 'has browser_arguments section' do
      expect(config_content).to include('browser_arguments:')
      expect(config_content).to include('chrome:')
      expect(config_content).to include('firefox:')
    end
  end

  shared_examples 'selenium config with timeout' do |project_name|
    subject(:config_content) { read_generated(project_name, 'config/config.yml') }

    let(:config) { YAML.safe_load(config_content, permitted_classes: [Symbol]) }

    it 'has timeout key' do
      expect(config).to have_key('timeout')
      expect(config['timeout']).to eq(10)
    end

    it 'has viewport section' do
      expect(config).to have_key('viewport')
      expect(config['viewport']['width']).to eq(1920)
      expect(config['viewport']['height']).to eq(1080)
    end
  end

  shared_examples 'config without driver_options' do |project_name|
    subject(:config_content) { read_generated(project_name, 'config/config.yml') }

    it 'does not have driver_options section' do
      expect(config_content).not_to include('driver_options:')
    end
  end

  shared_examples 'video config' do |project_name|
    subject(:config) { YAML.safe_load(read_generated(project_name, 'config/config.yml'), permitted_classes: [Symbol]) }

    it 'has video enabled at 5 fps and 1280 px max width' do
      expect(config['video']).to eq('enabled' => true, 'fps' => 5, 'max_width' => 1280)
    end
  end

  shared_examples 'trace config' do |project_name|
    it 'has tracing enabled with 200 steps and 20 MB, with the spec comments' do
      raw = read_generated(project_name, 'config/config.yml')
      config = YAML.safe_load(raw, permitted_classes: [Symbol])
      expect(config['trace']).to eq('enabled' => true, 'max_steps' => 200, 'max_mb' => 20)
      expect(raw.index('trace:')).to be > raw.index('video:')
      expect(raw.index('trace:')).to be < raw.index('login_state:')
    end
  end

  shared_examples 'no trace config' do |project_name|
    it 'has no trace block' do
      expect(read_generated(project_name, 'config/config.yml')).not_to include('trace')
    end
  end

  shared_examples 'screenshots config' do |project_name|
    it 'has the screenshots block between trace and login_state' do
      raw = read_generated(project_name, 'config/config.yml')
      config = YAML.safe_load(raw, permitted_classes: [Symbol])
      expect(config['screenshots']).to eq('threshold' => 0.2, 'max_diff_pixels' => 0)
      expect(raw).to include('# max_diff_ratio: 0.001')
      expect(raw.index('screenshots:')).to be > raw.index('trace:')
      expect(raw.index('screenshots:')).to be < raw.index('login_state:')
    end
  end

  shared_examples 'no screenshots config' do |project_name|
    it 'has no screenshots block' do
      expect(read_generated(project_name, 'config/config.yml')).not_to include('screenshots')
    end
  end

  shared_examples 'login state config' do |project_name|
    it 'has a login_state max_age of an hour' do
      config = YAML.safe_load(read_generated(project_name, 'config/config.yml'), permitted_classes: [Symbol])
      expect(config['login_state']).to eq('max_age' => 3600)
    end
  end

  # --- Web config per automation ---

  context 'with rspec and selenium' do
    name = "#{FrameworkIndex::RSPEC}_#{AutomationIndex::SELENIUM}"
    include_examples 'valid web config', name
    include_examples 'selenium config with timeout', name
    include_examples 'video config', name
    include_examples 'trace config', name
    include_examples 'screenshots config', name
    include_examples 'login state config', name
  end

  # --- Mobile config ---

  # Single-platform Appium projects have no config.yml; VideoHelper falls back to its defaults.
  context 'with rspec and cross platform' do
    include_examples 'video config', "#{FrameworkIndex::RSPEC}_#{AutomationIndex::CROSS_PLATFORM}"
    include_examples 'no trace config', "#{FrameworkIndex::RSPEC}_#{AutomationIndex::CROSS_PLATFORM}"
  end

  context 'with rspec and appium android' do
    subject(:caps) { read_generated("#{FrameworkIndex::RSPEC}_#{AutomationIndex::ANDROID}", 'config/capabilities.yml') }

    it 'contains expected configuration keys' do
      expect(caps).to include('platformName')
      expect(caps).to include('automationName')
      expect(caps).to include('deviceName')
    end

    it 'has platform capabilities' do
      expect(caps).to match(/platformName/i)
    end
  end

  # appium_lib connects to http://127.0.0.1:4723 and ignores a url capability, so none is generated.
  FRAMEWORKS.product(%w[android ios cross_platform]).each do |framework, automation|
    it "has no unused url capability or /wd/hub path in #{framework} #{automation} capabilities" do
      caps = read_generated("#{framework}_#{automation}", 'config/capabilities.yml')
      local = caps.split(/^browserstack:/).first
      expect(local).not_to match(/^\s*url:/)
      expect(local).not_to include('/wd/hub')
    end

    it "parses as YAML, BrowserStack block included, in #{framework} #{automation} capabilities" do
      caps = YAML.safe_load(read_generated("#{framework}_#{automation}", 'config/capabilities.yml'))
      browserstack = caps.fetch('browserstack')
      expect(browserstack).to have_key('app')
      expect(browserstack['app'].to_s).not_to start_with('app:')
    end
  end

  %w[android ios cross_platform].each do |automation|
    it "has no login_state in the #{automation} config" do
      Dir.glob(File.join("#{FrameworkIndex::RSPEC}_#{automation}", 'config', '*.yml')).each do |file|
        expect(File.read(file)).not_to include('login_state')
      end
    end
  end
end

describe 'Config timeout wiring' do
  FRAMEWORKS.each do |framework|
    # Single-platform Appium projects have no config.yml; the runtime falls back to its default of 10.
    %w[selenium cross_platform].each do |automation|
      it "sets timeout 10 in #{framework} #{automation}" do
        config = YAML.safe_load(read_generated("#{framework}_#{automation}", 'config/config.yml'), permitted_classes: [Symbol])
        expect(config['timeout']).to eq(10)
      end
    end
  end

  config_lines = [
    'timeout: 10 # seconds that finds, actions and assertions wait before failing',
    'strict: true # find_element fails when a locator matches more than one element; find_elements never does',
    'actionability: true # actions wait until the element is ready (visible, enabled, stable, receives events; ' \
    'on native apps visible and enabled); force: true skips it'
  ].freeze

  %w[rspec_selenium rspec_cross_platform].each do |project|
    it "writes timeout, strict and actionability in order in #{project}" do
      lines = read_generated(project, 'config/config.yml').lines.map(&:chomp)
      start = lines.index(config_lines.first)
      expect(start).not_to be_nil
      expect(lines[start, 3]).to eq(config_lines)
    end
  end

  FRAMEWORKS.product(%w[android ios cross_platform]).each do |framework, automation|
    it "saves the Appium port in the #{framework} #{automation} config" do
      config = YAML.safe_load(read_generated("#{framework}_#{automation}", 'config/config.yml'), permitted_classes: [Symbol])
      expect(config['appium_port']).to eq 4723
    end

    it "connects the #{framework} #{automation} driver to the saved port and BrowserStack as before" do
      helper = Dir.glob(File.join("#{framework}_#{automation}", '**', '*.rb')).map { |f| File.read(f) }
                  .find { |c| c.include?('def configure_driver') }
      expect(helper).to include("server_url: \"http://127.0.0.1:\#{appium_port}\"")
      expect(helper).to include("YAML.load_file('config/config.yml')['appium_port']")
      expect(helper).to include('hub-cloud.browserstack.com/wd/hub', "'appium_lib': { server_url: parsed_browserstack_url}")
    end
  end
end
