# frozen_string_literal: true

require 'bundler'
require 'open3'
require 'rbconfig'
require 'tmpdir'
require 'yaml'
require_relative '../support/local_github'

# A new project from start to finish: create it, change its settings, add a page and a test, and run that
# test in a real Chrome against a page served on this computer
RSpec.describe 'A project set up with raider', :browser do
  let(:root) { File.expand_path('../..', __dir__) }
  # LocalGitHub is a small web server: here it serves the shop
  let(:shop) { LocalGitHub.new }
  let(:html) do
    '<!doctype html><title>Shop</title><h1>Checkout</h1><button class="pay">Pay now</button>' \
      '<button class="pay">Pay later</button>'
  end

  let(:world) { File.realpath(Dir.mktmpdir) }

  before { shop.on('/shop/checkout', body: html, headers: { 'Content-Type' => 'text/html' }) }

  after do
    shop.stop
    FileUtils.rm_rf(world)
  end

  def project = File.join(world, 'shop')
  def path(file) = File.join(project, file)

  # The empty home hides the drivers Selenium keeps in the real one, so name the newest of those. It is only read.
  # Without one, Selenium still finds a chromedriver on PATH
  def chromedriver
    cached = Dir[File.join(Dir.home, '.cache/selenium/chromedriver/*/*/chromedriver{,.exe}')]
    ENV['SE_CHROMEDRIVER'] || cached.max_by { |file| Gem::Version.new(File.basename(File.dirname(file))) }
  end

  # A home folder of its own, and a place of its own for what Bundler writes, on top of the installed gems.
  # Selenium is told never to go online for a browser or driver
  def environment
    gems = File.join(world, 'gems')
    { 'HOME' => world, 'GEM_HOME' => gems, 'GEM_PATH' => [gems, *Gem.path].join(File::PATH_SEPARATOR),
      'SE_OFFLINE' => 'true', 'SE_AVOID_STATS' => 'true', 'SE_CHROMEDRIVER' => chromedriver }.compact
  end

  def run(*command, in_folder: project)
    env = environment
    Bundler.with_unbundled_env do
      out, status = Open3.capture2e(env, *command, chdir: in_folder)
      expect(status.success?).to be(true), "#{command.join(' ')} failed:\n#{out}"
      out
    end
  end

  def raider(*args, in_folder: project) = run(RbConfig.ruby, File.join(root, 'bin/raider'), *args, in_folder:)

  def edit(file, line, replacement)
    text = File.read(path(file))
    expect(text).to include(line)
    File.write(path(file), text.sub(line) { replacement })
  end

  def choose_settings
    raider('utility', 'url', "http://127.0.0.1:#{shop.port}/shop")
    raider('utility', 'browser', ':chrome', '--opts', 'no-sandbox', 'user-agent=raider-journey')
    raider('utility', 'headless', 'on')
    raider('utility', 'viewport', '900x700')
    raider('utility', 'strict', 'off')
    raider('utility', 'video', 'off')
    raider('utility', 'trace', 'off')
  end

  def add_a_page_and_a_test
    raider('generate', 'page', 'checkout')
    raider('generate', 'spec', 'checkout')
    edit('page_objects/pages/checkout.rb', '  # Actions', <<~RUBY.chomp)
      # Actions
        def heading = driver.find_element(css: 'h1').text
        def first_button = driver.find_element(css: '.pay').text
        def agent = driver.execute_script('return navigator.userAgent')
        def window_width = driver.manage.window.size.width
    RUBY
    edit('spec/checkout_page_spec.rb', "pending 'implement test'", <<~RUBY.chomp)
      File.write('seen.yml', { 'heading' => page.heading, 'button' => page.first_button,
                               'agent' => page.agent, 'width' => page.window_width }.to_yaml)
    RUBY
  end

  it 'runs the added test with the settings that were chosen' do
    raider('new', 'shop', '-p', 'framework:rspec', 'automation:selenium', 'examples:false', in_folder: world)
    choose_settings
    add_a_page_and_a_test

    # The Gemfile asks for the released gem; this checkout is the one under test
    edit('Gemfile', File.read(path('Gemfile'))[/^gem 'ruby_raider'.*$/], "gem 'ruby_raider', path: '#{root}'")
    run('bundle', 'install', '--local', '--quiet')
    out = run('bundle', 'exec', 'rspec', 'spec')

    expect(out).to include('1 example, 0 failures')
    # Two buttons match, so this passes only with strict off
    expect(YAML.load_file(path('seen.yml')))
      .to eq('heading' => 'Checkout', 'button' => 'Pay now', 'agent' => 'raider-journey', 'width' => 900)
    expect(shop.requests).to include('/shop/checkout')
    expect(Dir[path('{allure-results,results,tmp}/**/*.{webm,zip}')]).to be_empty
  end
end
