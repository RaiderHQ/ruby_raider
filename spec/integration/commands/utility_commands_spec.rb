require 'fileutils'
require 'pathname'
require 'socket'
require 'stringio'
require 'tmpdir'
require 'yaml'
require_relative '../../../lib/generators/common_generator'
require_relative '../../../lib/commands/utility_commands'
require_relative '../../../lib/scaffolding/scaffolding'
require_relative '../spec_helper'

describe UtilityCommands do
  let(:utility) { described_class }
  let(:name) { 'test' }

  orig_dir = Dir.pwd

  after do
    Dir.chdir orig_dir
  end

  context 'with a spec folder' do
    let(:new_path) { 'test_folder' }

    path = "#{FrameworkIndex::RSPEC}_#{AutomationIndex::SELENIUM}"

    before do
      Dir.chdir path
    end

    it 'changes the path for specs' do
      utility.new.invoke(:path, nil, %W[#{path} -s])
      config = YAML.load_file('config/config.yml')
      expect(config['spec_path']).to eql path
    end

    it 'updates the url' do
      utility.new.invoke(:url, nil, %w[test.com])
      config = YAML.load_file('config/config.yml')
      expect(config['url']).to eql 'test.com'
    end

    it 'updates the browser' do
      utility.new.invoke(:browser, nil, %w[:firefox])
      config = YAML.load_file('config/config.yml')
      expect(config['browser']).to eql 'firefox'
    end

    it 'updates the browser arguments for the current browser' do
      utility.new.invoke(:browser, nil, %w[:firefox --opts headless start-maximized start-fullscreen])
      config = YAML.load_file('config/config.yml')
      expect(config['browser_arguments']['firefox']).to eql %w[headless start-maximized start-fullscreen]
    end

    it 'changes the path for pages' do
      utility.new.invoke(:path, nil, %W[#{path}])
      config = YAML.load_file('config/config.yml')
      expect(config['page_path']).to eql path
    end

    it 'deletes the browser arguments when passed with the delete parameter' do
      utility.new.invoke(:browser, nil, %w[:firefox --opts headless --delete])
      config = YAML.load_file('config/config.yml')
      expect(config.dig('browser_arguments', 'firefox')).to eq([])
    end

    it 'deletes the browser arguments' do
      utility.new.invoke(:browser, nil, %w[:firefox --opts headless])
      utility.new.invoke(:browser, nil, %w[--delete])
      config = YAML.load_file('config/config.yml')
      expect(config.dig('browser_arguments', 'firefox')).to eq([])
    end
  end

  context 'with timeout and viewport commands' do
    path = "#{FrameworkIndex::RSPEC}_#{AutomationIndex::SELENIUM}"

    before do
      Dir.chdir path
    end

    it 'updates the timeout' do
      utility.new.invoke(:timeout, nil, %w[30])
      config = YAML.load_file('config/config.yml')
      expect(config['timeout']).to eq 30
    end

    it 'updates the viewport' do
      utility.new.invoke(:viewport, nil, %w[375x812])
      config = YAML.load_file('config/config.yml')
      expect(config['viewport']).to eq({ 'width' => 375, 'height' => 812 })
    end
  end

  # Generated drivers connect to appium_lib's default, http://127.0.0.1:4723, with no base path.
  it 'starts Appium on the default path the generated drivers connect to' do
    command = utility.new
    allow(command).to receive(:system)
    command.start_appium
    expect(command).to have_received(:system).with('appium')
  end

  describe 'start_appium port' do
    let(:tmp) { Dir.mktmpdir }
    let(:saved) { YAML.load_file('config/config.yml')['appium_port'] }

    before do
      Dir.chdir tmp
      FileUtils.mkdir_p('config')
      File.write('config/config.yml', YAML.dump({ 'platform' => 'ios' }))
    end

    after do
      Dir.chdir orig_dir
      FileUtils.rm_rf(tmp)
    end

    # Runs the command with a fake system. Returns what it started, its exit status and its messages.
    def start(port = nil)
      command = utility.new([], port ? { port: } : {})
      started = []
      allow(command).to receive(:system) { |*args| started << args }
      messages = []
      allow(command).to receive(:say_error) { |text, *| messages << text }
      status = begin
        command.start_appium
        0
      rescue SystemExit => e
        e.status
      end
      [started, status, messages.join("\n")]
    end

    it 'starts Appium on the port that is asked for and saves it in the project' do
      started, status, = start('4725')
      expect(started).to eq [%w[appium --port 4725]]
      expect(status).to eq 0
      expect(saved).to eq 4725
    end

    it 'uses the saved port when none is given' do
      File.write('config/config.yml', YAML.dump({ 'appium_port' => 4730 }))
      started, = start
      expect(started).to eq [%w[appium --port 4730]]
      expect(saved).to eq 4730
    end

    it 'uses 4723 when no port was saved, and saves nothing' do
      started, = start
      expect(started).to eq [%w[appium]]
      expect(saved).to be_nil
    end

    it 'starts Appium outside a project without saving anything' do
      FileUtils.rm_rf('config')
      started, = start('4725')
      expect(started).to eq [%w[appium --port 4725]]
      expect(File.exist?('config/config.yml')).to be false
    end

    ['abc', '0', '70000', '-1', '4725.5', '', '65536', '47 25', '0x10'].each do |bad|
      it "refuses #{bad.inspect}, starts nothing and keeps the saved port" do
        File.write('config/config.yml', YAML.dump({ 'appium_port' => 4730 }))
        started, status, output = start(bad)
        expect(started).to be_empty
        expect(status).to eq 1
        expect(output).to include('whole number from 1 to 65535')
        expect(saved).to eq 4730
      end
    end

    it 'accepts the limits 1 and 65535' do
      started, = start('65535')
      expect(started).to eq [%w[appium --port 65535]]
      expect(saved).to eq 65_535
      started, = start('1')
      expect(started).to eq [%w[appium --port 1]]
    end

    it 'names the port and says how to choose another one when it is in use' do
      allow(Socket).to receive(:tcp).with('127.0.0.1', 4725, any_args).and_return(true)
      started, status, output = start('4725')
      expect(started).to be_empty
      expect(status).to eq 1
      expect(output).to include('Port 4725 is already in use', 'raider utility start_appium --port')
      expect(saved).to be_nil
    end

    it 'also names the saved port when that one is in use, and keeps it' do
      File.write('config/config.yml', YAML.dump({ 'appium_port' => 4730 }))
      allow(Socket).to receive(:tcp).with('127.0.0.1', 4730, any_args).and_return(true)
      started, status, output = start
      expect(started).to be_empty
      expect(status).to eq 1
      expect(output).to include('Port 4730 is already in use', '--port')
      expect(saved).to eq 4730
    end

    %w[ios android cross_platform].each do |automation|
      it "gives no warning in a new #{automation} project" do
        FileUtils.mkdir_p('helpers')
        FileUtils.cp(File.join(orig_dir, "#{FrameworkIndex::RSPEC}_#{automation}", 'helpers/driver_helper.rb'), 'helpers')
        started, status, message = start('4725')
        expect([started, status, message]).to eq [[%w[appium --port 4725]], 0, '']
      end
    end

    it 'explains the port in its help' do
      expect { utility.start(%w[help start_appium]) }
        .to output(/--port.*4723.*saved/m).to_stdout
    end
  end
end
