# frozen_string_literal: true

require_relative '../support/command_world'

# The settings commands on the config of a project that `raider new` made
RSpec.describe UtilityCommands do # rubocop:disable RSpec/FilePath
  include CommandWorld

  before do
    raider('new', 'shop', '-p', 'framework:rspec', 'automation:selenium')
    Dir.chdir('shop')
  end

  def set(*args)
    code, out = raider('utility', *args)
    expect(code).to eq(0), out
    out
  end

  it 'writes each setting and leaves the others as they were' do
    before = config

    set('url', 'http://shop.test/')
    set('browser', ':firefox')
    set('viewport', '800x600')
    set('platform', 'android')
    set('path', 'my_pages')
    set('path', 'my_specs', '--spec')
    set('path', 'my_helpers', '--helper')

    expect(config).to eq(before.merge(
                           'url' => 'http://shop.test/', 'browser' => 'firefox', 'platform' => 'android',
                           'viewport' => { 'width' => 800, 'height' => 600 }, 'page_path' => 'my_pages',
                           'spec_path' => 'my_specs', 'helper_path' => 'my_helpers'
                         ))
  end

  def switch_all(word)
    %w[headless strict actionability video trace].map { |name| set(name, word) }.join
  end

  def switches
    [*config.values_at('headless', 'strict', 'actionability'), config.dig('video', 'enabled'),
     config.dig('trace', 'enabled')]
  end

  it 'switches headless, strict, actionability, video and trace off' do
    said = switch_all('off')

    expect(switches).to eq([false] * 5)
    expect(config['video']).to include('fps' => 5)
    expect(config['trace']).to include('max_steps' => 200)
    expect(said).to include('Headless mode disabled', 'Failure video disabled', 'Trace capture disabled')
  end

  it 'switches them on again' do
    switch_all('off')
    switch_all('on')

    expect(switches).to eq([true] * 5)
  end

  it 'sets and deletes the options of the chosen browser only' do
    firefox = config.dig('browser_arguments', 'firefox')

    set('browser', 'edge', '--opts', 'headless', 'kiosk')
    expect(config.dig('browser_arguments', 'edge')).to eq(%w[headless kiosk])

    set('browser_options', 'inprivate')
    expect(config.dig('browser_arguments', 'edge')).to eq(%w[inprivate])

    set('browser_options', '--delete')
    expect(config.dig('browser_arguments', 'edge')).to eq([])

    set('browser_options', 'kiosk')
    set('browser', '--delete')
    expect(config.dig('browser_arguments', 'edge')).to eq([])
    expect(config.dig('browser_arguments', 'firefox')).to eq(firefox)
  end

  [%w[browser edge], %w[browser_options kiosk], %w[browser_options --delete], %w[video off], %w[url http://x.test/]]
    .each do |args|
      it "keeps what was changed by hand since the last command when setting #{args.join(' ')}" do
        set('headless', 'on')
        File.write('config/config.yml', "added_by_hand: true\n", mode: 'a')

        set(*args)

        expect(config['added_by_hand']).to be(true)
      end
    end

  it 'gives a new browser an empty list of options, also in a config without any' do
    File.write('config/config.yml', "browser: chrome\n")

    set('browser', 'safari')

    expect(config['browser_arguments']).to eq('safari' => [])
  end

  it 'takes -p and -o for raid' do
    log = fake_tools('parallel_rspec')

    set('raid', '-p', '-o', 'spec/one_spec.rb')

    expect(File.read(log)).to start_with('parallel_rspec spec/')
  end

  it 'takes the short forms of its options' do
    set('browser', 'edge', '-o', 'kiosk')
    expect(config.dig('browser_arguments', 'edge')).to eq(['kiosk'])

    set('browser', '-d')
    expect(config.dig('browser_arguments', 'edge')).to eq([])

    set('browser_options', 'kiosk')
    set('browser_options', '-d')
    expect(config.dig('browser_arguments', 'edge')).to eq([])
  end

  it 'refuses an unknown video or trace action without touching the config' do
    before = File.read('config/config.yml')

    expect(raider('utility', 'video', 'maybe')).to match([1, /Unknown video command/])
    expect(raider('utility', 'trace', 'maybe')).to match([1, /Unknown trace command/])
    expect(File.read('config/config.yml')).to eq(before)
  end

  it 'reports the ffmpeg named by RAIDER_FFMPEG_PATH, without downloading one' do
    fake_tools('ffmpeg')
    ffmpeg = File.join(world, 'fake_bin/ffmpeg')
    original = ENV.fetch('RAIDER_FFMPEG_PATH', nil)
    ENV['RAIDER_FFMPEG_PATH'] = ffmpeg

    expect(set('video', 'install')).to eq("#{ffmpeg}\n")
    expect(set('video', 'status')).to eq("ffmpeg (RAIDER_FFMPEG_PATH): #{ffmpeg}\n")
  ensure
    ENV['RAIDER_FFMPEG_PATH'] = original
  end

  it 'runs spec/ with rspec, or parallel_rspec, and starts appium' do
    log = fake_tools('rspec', 'parallel_rspec', 'appium')

    set('raid')
    set('raid', '--parallel')
    set('start_appium')

    expect(File.readlines(log, chomp: true))
      .to eq(['rspec spec/ (in shop)', 'parallel_rspec spec/ (in shop)', 'appium  (in shop)'])
  end
end
