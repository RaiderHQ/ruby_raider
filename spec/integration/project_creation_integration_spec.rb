# frozen_string_literal: true

require 'tty/prompt/test'
require_relative '../support/command_world'
require_relative '../support/local_github'
require_relative '../../lib/utilities/desktop_downloader'

# `raider new`, with parameters and through the real menu. `gem` and `bundle` are fakes: they would go online
RSpec.describe RubyRaider::Raider do # rubocop:disable RSpec/FilePath
  include CommandWorld

  def files(project)
    Dir.glob('**/*', File::FNM_DOTMATCH, base: project).select { |f| File.file?(File.join(project, f)) }.sort
  end

  def new_project(*params)
    code, out = raider('new', 'shop', '-p', 'framework:rspec', *params)
    expect(code).to eq(0), out
    out
  end

  # Answers the questions with these keys, in order
  def through_the_menu(keys)
    prompt = TTY::Prompt::Test.new
    prompt.input << keys
    prompt.input.rewind
    allow(TTY::Prompt).to receive(:new).and_return(prompt)
    fake_tools('gem', 'bundle')
    code, out = raider('new', 'shop')
    [code, out + prompt.output.string]
  end

  let(:enter) { "\r" }
  let(:down) { "\e[B" }

  # Every file of a project, so that one that goes missing is noticed
  common = %w[.gitignore .reek.yml .rspec .rubocop.yml Gemfile Rakefile Readme.md helpers/driver_helper.rb
              helpers/spec_helper.rb helpers/video_helper.rb]
  web = common + %w[.github/workflows/test_pipeline.yml config/config.yml helpers/network_helper.rb
                    helpers/screenshot_helper.rb helpers/session_state.rb helpers/trace_helper.rb
                    page_objects/abstract/component.rb page_objects/abstract/page.rb]
  phone = common + %w[.github/workflows/appium_pipeline.yml config/capabilities.yml helpers/gesture_helper.rb
                      page_objects/abstract/page.rb page_objects/pages/home.rb page_objects/pages/pdp.rb
                      spec/pdp_page_spec.rb]
  {
    'selenium' => web + %w[models/data/users.yml models/model_factory.rb page_objects/pages/account.rb
                           page_objects/pages/login.rb spec/login_page_spec.rb],
    'selenium examples:false' => web + %w[page_objects/components/.keep page_objects/pages/.keep spec/.keep],
    'ios' => phone + %w[config/config.yml],
    'android' => phone + %w[config/config.yml],
    'cross_platform' => phone + %w[config/config.yml helpers/appium_helper.rb]
  }.each do |kind, expected|
    it "writes exactly the files of a #{kind} project, and no require that leads nowhere" do
      automation, *params = kind.split
      new_project("automation:#{automation}", *params)

      expect(files('shop')).to match_array(expected)
      expect(missing_requires('shop')).to be_empty
    end
  end

  def missing_requires(project)
    Dir["#{project}/**/*.rb"].flat_map do |file|
      File.read(file).scan(/^\s*require_relative '(.+)'$/).flatten
          .reject { |path| File.file?("#{File.expand_path(path, File.dirname(file))}.rb") }
    end
  end

  it 'asks for this version of ruby_raider in the Gemfile' do
    new_project('automation:selenium')
    major, minor = File.read(File.join(__dir__, '../../lib/version')).strip.split('.')

    expect(File.read('shop/Gemfile')).to include("gem 'ruby_raider', '~> #{major}.#{minor}'\n")
  end

  %w[azure axe_addon no_examples].each do |name|
    it "does not read a project's name, #{name}, as an option" do
      expect(raider('new', name, '-p', 'automation:selenium', 'examples:true').first).to eq(0)

      expect(files(name)).to include('.github/workflows/test_pipeline.yml', 'spec/login_page_spec.rb')
      expect(files(name)).not_to include('azure-pipelines.yml', 'spec/accessibility_spec.rb')
    end
  end

  it 'takes the framework and examples in any case' do
    code, out = raider('new', 'shop', '-p', 'framework:RSpec', 'automation:selenium', 'examples:FALSE')

    expect(code).to eq(0), out
    expect(files('shop')).to include('spec/.keep')
  end

  it 'refuses an unknown framework, and names the values examples may have' do
    expect(raider('new', 'shop', '-p', 'framework:minitest', 'automation:selenium'))
      .to match([1, /Invalid framework "minitest"/])
    expect(raider('new', 'shop', '-p', 'automation:selenium', 'examples:no'))
      .to match([1, /Allowed values: true, false/])
    expect(Dir).not_to exist('shop')
  end

  %w[-h --help].each do |flag|
    it "shows the help of new for #{flag}, and creates nothing" do
      # Fails at once, instead of waiting at the menu for an answer
      allow(TTY::Prompt).to receive(:new).and_raise('the menu started')

      code, out = raider('new', flag)

      expect([code, out]).to match([0, /new \[PROJECT_NAME\]/])
      expect(Dir.children('.')).to be_empty
    end
  end

  it 'shows the same help for the short name of new' do
    allow(TTY::Prompt).to receive(:new).and_raise('the menu started')

    expect(raider('n', '-h')).to match([0, /new \[PROJECT_NAME\]/])
    expect(Dir.children('.')).to be_empty
  end

  it 'answers to the short names of its commands' do
    expect(raider('n', 'shop', '-p', 'automation:selenium').first).to eq(0)
    expect(raider('v')).to match([0, /happy testing/])
    Dir.chdir('shop') do
      expect(raider('g', 'page', 'cart').first).to eq(0)
      expect(raider('u', 'headless', 'off')).to match([0, /Headless mode disabled/])
    end
    %w[schedule sc].each { |name| expect(raider(name, 'help')).to match([0, /schedule add/]) }
  end

  it 'makes a web project with example pages and tests' do
    new_project('automation:selenium')

    expect(files('shop')).to include(
      '.github/workflows/test_pipeline.yml', 'config/config.yml', 'helpers/spec_helper.rb',
      'page_objects/pages/login.rb', 'page_objects/pages/account.rb', 'models/data/users.yml',
      'spec/login_page_spec.rb'
    )
    expect(files('shop')).not_to include('spec/accessibility_spec.rb', 'config/capabilities.yml')
    expect(ruby_files_with_syntax_errors('shop')).to be_empty
  end

  def drivers(capabilities)
    capabilities.values_at('platformName').push(capabilities.dig('appium:options', 'automationName'))
  end

  { 'ios' => %w[iOS XCUITest], 'android' => %w[Android UiAutomator2] }.each do |automation, expected|
    it "asks Appium for #{expected.last} in an #{automation} project" do
      new_project("automation:#{automation}")

      expect(drivers(YAML.load_file('shop/config/capabilities.yml'))).to eq(expected)
    end
  end

  it 'asks Appium for the right driver on each side of a cross-platform project' do
    new_project('automation:cross_platform')
    capabilities = YAML.load_file('shop/config/capabilities.yml')

    expect(drivers(capabilities['ios'])).to eq(%w[iOS XCUITest])
    expect(drivers(capabilities['android'])).to eq(%w[Android UiAutomator2])
  end

  it 'gives a phone project Appium and none of the browser files' do
    new_project('automation:ios')

    expect(File.read('shop/Gemfile')).to include("gem 'appium_lib'")
    expect(File.read('shop/Gemfile')).not_to include('selenium-webdriver')
    expect(files('shop').grep(/session_state|trace_helper|network_helper|screenshot_helper|component|login/))
      .to be_empty
  end

  it 'starts Chrome and Firefox without their sandbox, as containers need' do
    new_project('automation:selenium')

    expect(config('shop')['browser_arguments'].values_at('chrome', 'firefox')).to all(include('no-sandbox'))
  end

  it 'makes an empty Azure project with axe' do
    code, = raider('new', 'shop', '-p', 'framework:rspec', 'automation:selenium', 'ci:azure', 'examples:false',
                   '--accessibility')

    expect(code).to eq(0)
    expect(files('shop')).to include('azure-pipelines.yml', 'spec/.keep', 'page_objects/pages/.keep')
    expect(files('shop').grep(/_spec\.rb|login|\.github/)).to be_empty
    expect(File.read('shop/Gemfile')).to include('axe-core-rspec')
  end

  %w[ios android cross_platform].each do |automation|
    it "makes an #{automation} project" do
      out = new_project("automation:#{automation}", 'ci:azure')

      expect(out).to include('not available yet')
      expect(files('shop')).to include('config/capabilities.yml', 'helpers/gesture_helper.rb',
                                       'page_objects/pages/home.rb', 'spec/pdp_page_spec.rb')
      expect(files('shop').include?('helpers/appium_helper.rb')).to eq(automation == 'cross_platform')
      expect(files('shop')).to include('config/config.yml') # it keeps the Appium port
      expect(ruby_files_with_syntax_errors('shop')).to be_empty
    end
  end

  it 'leaves the web accessibility gems out of a phone project' do
    new_project('automation:android', '--accessibility')

    expect(File.read('shop/Gemfile')).not_to include('axe')
  end

  it 'keeps a pages folder, and none for components, in an empty phone project' do
    new_project('automation:ios', 'examples:false')

    expect(files('shop')).to include('page_objects/pages/.keep')
    expect(Dir).not_to exist('shop/page_objects/components')
  end

  it 'takes the automation in any case, with no framework named and GitHub as CI' do
    code, out = raider('new', 'shop', '-p', 'automation:Selenium', 'ci:github')

    expect(code).to eq(0), out
    expect(files('shop')).to include('.github/workflows/test_pipeline.yml', 'spec/login_page_spec.rb')
  end

  it 'refuses an unknown automation and a bad examples value, writing nothing' do
    expect(raider('new', 'shop', '-p', 'automation:watir')).to match([1, /Invalid automation "watir". Allowed values: selenium, ios, android, cross_platform/])
    expect(raider('new', 'shop', '-p', 'automation:selenium', 'examples:no')).to match([1, /Invalid examples "no"/])
    expect(Dir).not_to exist('shop')
  end

  it 'builds what the menu answers ask for, then installs its gems' do
    code, out = through_the_menu([enter, enter, enter, down, enter, "n\r"].join)

    expect(code).to eq(0), out
    expect(files('shop')).to include('azure-pipelines.yml', 'spec/accessibility_spec.rb', 'spec/login_page_spec.rb')
    expect(File.readlines(File.join(world, 'fake_bin/calls.log'), chomp: true))
      .to eq(['gem install bundler (in shop)', 'bundle install (in shop)'])
  end

  it 'builds a phone project from the menu' do
    code, out = through_the_menu([down, enter, down, enter, down, enter, "n\r"].join)

    expect(code).to eq(0), out
    expect(File.read('shop/config/capabilities.yml')).to include('Android')
    expect(files('shop')).not_to include('spec/pdp_page_spec.rb')
  end

  it 'downloads Raider Desktop when the menu offer is accepted' do
    github = LocalGitHub.new
    github.release
    FileUtils.mkdir_p('home/Downloads')
    ENV['RAIDER_TEST_GITHUB_PORT'] = github.port.to_s
    DesktopDownloader.clear_cache

    code, out = through_the_menu([down, enter, enter, enter, "y\r"].join)

    expect(code).to eq(0), out
    saved = Dir['home/Downloads/*']
    expect(saved.size).to eq(1)
    expect(File.binread(saved.first)).to eq(LocalGitHub::BODY)
  ensure
    github&.stop
    DesktopDownloader.clear_cache
  end

  it 'tells its version' do
    expect(raider('version')).to eq([0, "The version is #{File.read(File.join(__dir__, '../../lib/version')).strip}, happy testing!\n"])
  end
end
