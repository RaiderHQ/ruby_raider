# frozen_string_literal: true

require 'tmpdir'
require 'yaml'
require_relative 'content_helper'

# Loads the generated DriverHelper with a stand-in for Appium::Driver and looks at what it connects to.
describe 'Generated driver port' do
  let(:driver_class) { Class.new { def self.new(*); end } }

  def connect(project, port_setting, env = {})
    source = read_generated(project, 'helpers/driver_helper.rb').lines.reject { |l| l.match?(/^require ['"](appium_lib|ruby_raider)/) }.join
    mod = Module.new
    mod.module_eval(source.sub('module DriverHelper', 'module Helper'), project)
    host = Object.new.extend(mod.const_get(:Helper))
    calls = []
    stub_const('Appium::Driver', driver_class)
    allow(driver_class).to receive(:new) { |*args| calls << args }
    Dir.mktmpdir do |dir|
      FileUtils.cp_r(File.join(project, 'config'), dir)
      config = YAML.safe_load_file(File.join(dir, 'config/config.yml'), permitted_classes: [Symbol]) || {}
      config['appium_port'] = port_setting unless port_setting == :none
      config.delete('appium_port') if port_setting == :none
      File.write(File.join(dir, 'config/config.yml'), YAML.dump(config))
      Dir.chdir(dir) do
        env.each { |k, v| ENV[k] = v }
        begin
          host.send(:configure_driver)
        ensure
          env.each_key { |k| ENV.delete(k) }
        end
      end
    end
    calls.first
  end

  FRAMEWORKS.product(%w[android ios cross_platform]).each do |framework, automation|
    project = "#{framework}_#{automation}"

    it "connects the #{project} tests to the saved port" do
      args = connect(project, 4725)
      expect(args.first.dig(:'appium_lib', :server_url)).to eq 'http://127.0.0.1:4725'
    end

    it "connects the #{project} tests to 4723 when no port was saved" do
      args = connect(project, :none)
      expect(args.first.dig(:'appium_lib', :server_url)).to eq 'http://127.0.0.1:4723'
    end

    it "keeps the BrowserStack address for the #{project} tests whatever port is saved" do
      args = connect(project, 4725, 'TEST_ENV' => 'browserstack', 'BROWSERSTACK_USER' => 'u', 'BROWSERSTACK_KEY' => 'k')
      expect(args.first.dig(:'appium_lib', :server_url)).to eq 'https://u:k@hub-cloud.browserstack.com/wd/hub'
    end
  end
end
