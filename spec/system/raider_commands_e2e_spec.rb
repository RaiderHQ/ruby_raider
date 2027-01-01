# frozen_string_literal: true

require 'open3'
require 'pty'
require 'rbconfig'
require 'timeout'
require 'tmpdir'
require 'yaml'
require_relative '../support/fake_tools'
require_relative '../support/local_github'

# The real `raider` command, run the way a user runs it. It gets a home folder of its own, its way to
# GitHub leads to this computer, and programs that would install or serve are fakes
RSpec.describe 'raider', :browser do
  let(:root) { File.expand_path('../..', __dir__) }
  let(:github) { LocalGitHub.new }
  let(:world) { File.realpath(Dir.mktmpdir) }
  let(:home) { File.join(world, 'home') }
  let(:bin) { File.join(world, 'fake_bin') }

  before { FileUtils.mkdir_p(File.join(home, 'Downloads')) }

  after do
    github.stop
    FileUtils.rm_rf(world)
  end

  def environment
    route = File.join(root, 'spec/support/github_route.rb')
    { 'HOME' => home, 'PATH' => FakeTools.path_with(bin), 'RAIDER_TEST_GITHUB_PORT' => github.port.to_s,
      'RUBYOPT' => "#{ENV.fetch('RUBYOPT', '')} -r#{route}" }
  end

  def command(args) = [environment, RbConfig.ruby, File.join(root, 'bin/raider'), *args]

  # Returns [exit code, stdout, stderr]
  def raider(*args, in_folder: world)
    out, err, status = Open3.capture3(*command(args), chdir: in_folder)
    [status.exitstatus, out, err]
  end

  def succeed(*args, in_folder: world)
    code, out, err = raider(*args, in_folder:)
    expect(code).to eq(0), "raider #{args.join(' ')} exited #{code}\n#{out}\n#{err}"
    out
  end

  def project = File.join(world, 'shop')
  def config = YAML.load_file(File.join(project, 'config/config.yml'))
  def files(pattern) = Dir.glob(pattern, File::FNM_DOTMATCH, base: project).sort

  def new_project(*params)
    succeed('new', 'shop', '-p', 'framework:rspec', 'automation:selenium', *params)
  end

  describe 'on a new project' do
    before { new_project }

    it 'changes the settings' do
      {
        %w[url http://shop.test/] => '', %w[browser :firefox --opts headless] => '',
        %w[viewport 800x600] => '', %w[platform android] => '', %w[path my_pages] => '',
        %w[path my_specs -s] => '', %w[path my_helpers --helper] => '',
        %w[headless off] => 'Headless mode disabled', %w[strict off] => 'Strict mode disabled',
        %w[actionability off] => 'Actionability disabled', %w[video off] => 'Failure video disabled',
        %w[trace off] => 'Trace capture disabled'
      }.each do |args, said|
        expect(succeed('utility', *args, in_folder: project)).to include(said)
      end

      expect(config).to include('url' => 'http://shop.test/', 'browser' => 'firefox', 'platform' => 'android',
                                'viewport' => { 'width' => 800, 'height' => 600 }, 'page_path' => 'my_pages',
                                'spec_path' => 'my_specs', 'helper_path' => 'my_helpers', 'headless' => false,
                                'strict' => false, 'actionability' => false)
      expect(config['browser_arguments']['firefox']).to eq(%w[headless])
      expect([config.dig('video', 'enabled'), config.dig('trace', 'enabled')]).to eq([false, false])
    end

    it 'sets and deletes browser options' do
      succeed('utility', 'browser', ':firefox', in_folder: project)
      succeed('utility', 'browser_options', 'kiosk', 'private', in_folder: project)
      expect(config['browser_arguments']['firefox']).to eq(%w[kiosk private])
      succeed('utility', 'browser', '--delete', in_folder: project)
      expect(config['browser_arguments']['firefox']).to eq([])
    end

    it 'adds files where the settings and --path say' do
      succeed('utility', 'path', 'my_pages', in_folder: project)
      succeed('generate', 'scaffold', 'cart', 'user', in_folder: project)
      succeed('generate', 'helper', 'cart', in_folder: project)
      succeed('generate', 'component', 'menu', in_folder: project)
      succeed('generate', 'page', 'search', '--path', 'elsewhere', in_folder: project)
      succeed('generate', 'spec', 'search', '-p', 'more_specs', in_folder: project)

      expect(files('{my_pages,elsewhere,more_specs,helpers,page_objects/components}/{cart,user,search,menu}*'))
        .to eq(%w[elsewhere/search_page.rb helpers/cart_helper.rb more_specs/search_spec.rb
                  my_pages/cart_page.rb my_pages/user_page.rb page_objects/components/menu.rb])
      expect(File.read(File.join(project, 'spec/cart_page_spec.rb')))
        .to include("require_relative '../my_pages/cart_page'")
    end

    it 'keeps a page written by hand when the answer to overwrite is no' do
      succeed('generate', 'page', 'cart', in_folder: project)
      File.write(File.join(project, 'page_objects/pages/cart.rb'), '# written by hand')

      out, = Open3.capture3(*command(%w[generate page cart]), chdir: project, stdin_data: "n\n")

      expect(out).to include('Overwrite')
      expect(File.read(File.join(project, 'page_objects/pages/cart.rb'))).to eq('# written by hand')
    end

    it 'turns a typed class name into the file name under --path' do
      succeed('generate', 'page', 'CartPage', '--path', 'elsewhere', in_folder: project)

      expect(files('elsewhere/*.rb')).to eq(%w[elsewhere/cart_page.rb])
    end

    it 'turns a typed component name into its file name' do
      succeed('generate', 'component', 'MainMenu', in_folder: project)

      expect(files('page_objects/components/*.rb')).to eq(%w[page_objects/components/main_menu.rb])
    end

    it 'writes a nested page its spec can find, and splits a name after a digit' do
      succeed('generate', 'scaffold', 'admin_panel/users', 'Step2Page', in_folder: project)

      page = File.join(project, 'page_objects/pages/admin_panel/users.rb')
      _, err, status = Open3.capture3(RbConfig.ruby, '-I', File.join(root, 'lib'), '-e',
                                      'require ARGV[0]; AdminPanel::UsersPage', page)
      expect(status.success?).to be(true), err
      expect(files('page_objects/pages/step2*')).to eq(%w[page_objects/pages/step2.rb])
    end

    it 'exits 1 on an action it does not know' do
      expect(raider('utility', 'video', 'maybe', in_folder: project)).to match([1, '', /Unknown video command/])
      expect(raider('utility', 'trace', 'maybe', in_folder: project)).to match([1, '', /Unknown trace command/])
    end

    it 'runs the tests with rspec or parallel_rspec, and starts appium' do
      log = FakeTools.in(bin, 'rspec', 'parallel_rspec', 'appium')

      succeed('utility', 'raid', in_folder: project)
      succeed('utility', 'raid', '-p', in_folder: project)
      succeed('utility', 'start_appium', in_folder: project)

      expect(File.readlines(log, chomp: true))
        .to eq(['rspec spec/ (in shop)', 'parallel_rspec spec/ (in shop)', 'appium  (in shop)'])
    end
  end

  it 'makes an iOS project that asks Appium for XCUITest' do
    succeed('new', 'shop', '-p', 'framework:rspec', 'automation:ios')

    capabilities = YAML.load_file(File.join(project, 'config/capabilities.yml'))
    expect(capabilities.dig('appium:options', 'automationName')).to eq('XCUITest')
  end

  describe 'utility desktop' do
    def saved = Dir[File.join(home, 'Downloads/*')]

    it 'downloads into the Downloads folder' do
      github.release

      out = succeed('utility', 'desktop')

      expect(out).to include('downloaded successfully')
      expect(saved.size).to eq(1)
      expect(File.binread(saved.first)).to eq(LocalGitHub::BODY)
    end

    it 'leaves one whole file after downloading twice' do
      github.release

      2.times { succeed('utility', 'desktop') }

      expect(saved.map { |file| File.binread(file) }).to eq([LocalGitHub::BODY])
    end

    it 'exits 1 when the download fails' do
      github.release
      LocalGitHub::ASSETS.each { |name| github.on("/download/#{name}", status: 500) }

      code, _, err = raider('utility', 'desktop')

      expect([code, err]).to match([1, /Download failed: 500 Internal Server Error/])
      expect(saved).to be_empty
    end

    it 'says so without a connection' do
      github.stop

      expect(succeed('utility', 'desktop')).to include('Could not reach GitHub releases')
      expect(saved).to be_empty
    end

    it 'saves nothing when there is no version for this computer' do
      github.release(['source.zip'])

      _, _, err = raider('utility', 'desktop')

      expect(err).to include('No desktop release found')
      expect(saved).to be_empty
    end
  end

  describe 'new, through the menu' do
    def installs = File.join(bin, 'calls.log')

    before { FakeTools.in(bin, 'gem', 'bundle') }

    def down = "\e[B"

    # Types each answer once its question is on the screen
    def answer(*steps)
      screen = +''
      PTY.spawn(*command(%w[new shop]), chdir: world) do |output, input, pid|
        Timeout.timeout(60) do
          steps.each do |question, keys|
            screen << output.readpartial(4096) until screen.include?(question)
            input.write(keys)
          end
          loop { screen << output.readpartial(4096) }
        rescue EOFError, Errno::EIO
          Process.wait(pid)
        end
      end
      screen
    end

    it 'builds the web project that was asked for and installs its gems' do
      screen = answer(['automation framework', "\r"], ['example tests?', "\r"], ['accessibility testing', "\r"],
                      ['CI provider?', "#{down}\r"], ['Raider Desktop', "n\r"])

      expect(screen).to include('CI: Azure Pipelines', 'You have chosen to use Rspec with selenium')
      expect(files('{azure-pipelines.yml,spec/*_spec.rb}'))
        .to eq(%w[azure-pipelines.yml spec/accessibility_spec.rb spec/login_page_spec.rb])
      expect(File.readlines(installs, chomp: true))
        .to eq(['gem install bundler (in shop)', 'bundle install (in shop)'])
      expect(github.requests).to be_empty
    end

    it 'builds a phone project and downloads Raider Desktop' do
      github.release

      screen = answer(['automation framework', "#{down}\r"], ['mobile platform', "#{down}\r"],
                      ['example tests?', "#{down}\r"], ['Raider Desktop', "y\r"])

      expect(screen).to include('Downloaded to:')
      expect(File.read(File.join(project, 'config/capabilities.yml'))).to include('Android')
      expect(files('spec/*_spec.rb')).to be_empty
      expect(Dir[File.join(home, 'Downloads/*')].size).to eq(1)
    end

    it 'leaves without creating anything on Quit' do
      answer(['automation framework', "#{down}#{down}\r"])

      expect(Dir).not_to exist(project)
    end
  end
end
