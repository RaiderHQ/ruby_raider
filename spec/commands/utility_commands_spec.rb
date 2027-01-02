# frozen_string_literal: true

require 'fileutils'
require 'socket'
require 'yaml'
require_relative '../../lib/ruby_raider'

RSpec.describe UtilityCommands do
  let(:tmp_dir) { 'tmp_utility_commands_test' }

  before do
    FileUtils.mkdir_p("#{tmp_dir}/config")
    Dir.chdir(tmp_dir)
    File.write('config/config.yml', "browser: chrome\ntimeout: 10\n")
    Utilities.instance_variable_set(:@config, nil)
  end

  after do
    Dir.chdir('..')
    FileUtils.rm_rf(tmp_dir)
    Utilities.instance_variable_set(:@config, nil)
  end

  describe 'strict' do
    it 'writes strict: false for off' do
      described_class.new.invoke(:strict, nil, %w[off])
      expect(YAML.load_file('config/config.yml')['strict']).to be false
    end

    it 'writes strict: true for on' do
      described_class.new.invoke(:strict, nil, %w[on])
      expect(YAML.load_file('config/config.yml')['strict']).to be true
    end
  end

  describe 'actionability' do
    it 'writes actionability: true for on' do
      described_class.new.invoke(:actionability, nil, %w[on])
      expect(YAML.load_file('config/config.yml')['actionability']).to be true
    end

    it 'writes actionability: false for off' do
      described_class.new.invoke(:actionability, nil, %w[off])
      expect(YAML.load_file('config/config.yml')['actionability']).to be false
    end
  end

  describe 'help' do
    it 'lists both toggles' do
      expect { described_class.start(%w[help]) }
        .to output(%r{actionability \[on/off\].*strict \[on/off\]}m).to_stdout
    end
  end
end

RSpec.describe UtilityCommands, '#start_appium' do
  let(:tmp_dir) { 'tmp_start_appium_test' }
  let(:saved) { YAML.load_file('config/config.yml')['appium_port'] }

  before do
    FileUtils.mkdir_p("#{tmp_dir}/config")
    Dir.chdir(tmp_dir)
    File.write('config/config.yml', YAML.dump({ 'timeout' => 10 }))
    Utilities.instance_variable_set(:@config, nil)
  end

  after do
    Dir.chdir('..')
    FileUtils.rm_rf(tmp_dir)
    Utilities.instance_variable_set(:@config, nil)
  end

  # Returns what the fake system started, the exit status and the error messages.
  def start(port = nil)
    command = described_class.new([], port ? { port: } : {})
    started = []
    messages = []
    allow(command).to receive(:system) { |*args| started << args }
    allow(command).to receive(:say_error) { |text, *| messages << text }
    status = begin
      command.start_appium
      0
    rescue SystemExit => e
      e.status
    end
    [started, status, messages.join("\n")]
  end

  it 'starts Appium on the given port and saves it' do
    started, status, = start('4725')
    expect([started, status, saved]).to eq [[%w[appium --port 4725]], 0, 4725]
  end

  it 'uses the saved port without a port' do
    File.write('config/config.yml', YAML.dump({ 'appium_port' => 4730 }))
    expect(start.first).to eq [%w[appium --port 4730]]
  end

  it 'starts plain appium and saves nothing when no port was saved' do
    started, = start
    expect(started).to eq [%w[appium]]
    expect(saved).to be_nil
  end

  it 'starts plain appium for 4723' do
    expect(start('4723').first).to eq [%w[appium]]
  end

  it 'does not save the port outside a project' do
    FileUtils.rm_rf('config')
    started, = start('4725')
    expect([started, File.exist?('config/config.yml')]).to eq [[%w[appium --port 4725]], false]
  end

  %w[abc 0 70000 -1 4725.5 65536 123456].push('').each do |bad|
    it "refuses #{bad.inspect} and keeps the saved port" do
      File.write('config/config.yml', YAML.dump({ 'appium_port' => 4730 }))
      started, status, message = start(bad)
      expect([started, status, saved]).to eq [[], 1, 4730]
      expect(message).to include('whole number from 1 to 65535')
    end
  end

  it 'refuses a port that is in use, names it and saves nothing' do
    allow(Socket).to receive(:tcp).with('127.0.0.1', 4725, any_args).and_return(true)
    started, status, message = start('4725')
    expect([started, status, saved]).to eq [[], 1, nil]
    expect(message).to include('Port 4725 is already in use', 'raider utility start_appium --port')
  end

  it 'refuses a port that only answers on IPv6' do
    allow(Socket).to receive(:tcp).with('127.0.0.1', 4725, any_args).and_raise(Errno::ECONNREFUSED)
    allow(Socket).to receive(:tcp).with('::1', 4725, any_args).and_return(true)
    started, status, message = start('4725')
    expect([started, status]).to eq [[], 1]
    expect(message).to include('Port 4725 is already in use')
  end

  it 'refuses a port that a real program is listening on' do
    server = begin
      TCPServer.new('127.0.0.1', 0)
    rescue SystemCallError => e
      skip "this machine does not let a test listen on a port (#{e.class})"
    end
    port = server.addr[1]
    started, status, message = start(port.to_s)
    expect([started, status]).to eq [[], 1]
    expect(message).to include("Port #{port} is already in use")
  ensure
    server&.close
  end

  it 'refuses a saved port that was edited by hand to something else than a port' do
    File.write('config/config.yml', YAML.dump({ 'appium_port' => 'abc' }))
    started, status, message = start
    expect([started, status]).to eq [[], 1]
    expect(message).to include("'abc' is not a valid port", 'whole number from 1 to 65535')
    expect(saved).to eq 'abc'
  end

  describe 'the warning for a project whose tests ignore the saved port' do
    let(:old_helper) { "require 'appium_lib'\nmodule DriverHelper\n  def configure_driver = Appium::Driver.new({ caps: 1 })\nend\n" }

    before { FileUtils.mkdir_p('helpers') }

    it 'warns, with the lines to add, but still starts Appium on the chosen port' do
      File.write('helpers/driver_helper.rb', old_helper)
      started, status, message = start('4725')
      expect([started, status]).to eq [[%w[appium --port 4725]], 0]
      expect(message).to include('still connect to port 4723, not 4725', "['appium_port']", 'server_url', 'configure_driver')
    end

    it 'saves the port in an older phone project that has no config.yml, and the lines it names then work' do
      File.delete('config/config.yml')
      File.write('config/capabilities.yml', "platformName: iOS\n")
      File.write('helpers/driver_helper.rb', old_helper)
      _, _, message = start('4725')
      expect(YAML.load_file('config/config.yml')).to eq({ 'appium_port' => 4725 })
      lines = message[/def appium_port.*?^  end$/m]
      expect(lines).not_to be_nil
      host = Object.new
      host.instance_eval(lines)
      expect(host.appium_port).to eq 4725
      File.delete('config/config.yml')
      expect(host.appium_port).to eq 4723
    end

    it 'does not warn when the helper reads the saved port' do
      File.write('helpers/driver_helper.rb', "#{old_helper}# appium_port\n")
      expect(start('4725').last).to eq ''
    end

    it 'does not warn for 4723, for a web project, or without a helper' do
      File.write('helpers/driver_helper.rb', old_helper)
      expect(start('4723').last).to eq ''
      File.write('helpers/driver_helper.rb', "require 'selenium-webdriver'\n")
      expect(start('4725').last).to eq ''
      FileUtils.rm('helpers/driver_helper.rb')
      expect(start('4725').last).to eq ''
    end
  end

  it 'treats a refused connection as a free port' do
    allow(Socket).to receive(:tcp).and_raise(Errno::ECONNREFUSED)
    expect(start('4725').first).to eq [%w[appium --port 4725]]
  end

  it 'explains the port in its help' do
    expect { described_class.start(%w[help start_appium]) }.to output(/--port.*4723.*saved/m).to_stdout
  end
end
