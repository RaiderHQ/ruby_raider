# frozen_string_literal: true

# rubocop:disable RSpec/MultipleMemoizedHelpers
require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'
require 'yaml'
require_relative '../../lib/ruby_raider/ffmpeg'
require_relative '../runtime/support/stand_in_internet'

# `raider utility video` as a person runs it, against a stand-in for the internet and a cache of its own.
# Linux on ARM has no released ffmpeg to ask for.
RSpec.describe 'raider utility video', :browser, if: RubyRaider::Ffmpeg.platform do
  let(:dir) { Dir.mktmpdir('raider-video-command') }
  let(:cache) { File.join(dir, 'cache') }
  let(:internet) { Raider::Spec::StandInInternet.new }
  let(:url) { RubyRaider::Ffmpeg::MANIFEST[:assets].fetch(RubyRaider::Ffmpeg.platform)[:url] }
  let(:elsewhere) { 'https://files.example.test/ffmpeg' }
  let(:cached) { RubyRaider::Ffmpeg.cached_path(env: { 'RAIDER_CACHE_DIR' => cache }) }

  after do
    internet.close
    FileUtils.rm_rf(dir)
  end

  def raider(action, env = {})
    own = internet.env.merge('RAIDER_CACHE_DIR' => cache, 'RAIDER_FFMPEG_PATH' => nil).merge(env)
    out, err, status = Open3.capture3(own, RbConfig.ruby, File.expand_path('../../bin/raider', __dir__),
                                      'utility', 'video', action, chdir: dir)
    [out, err, status.exitstatus]
  end

  def script(name, mode = 0o755)
    File.join(dir, name).tap do |path|
      File.write(path, "#!/bin/sh\n")
      File.chmod(mode, path)
    end
  end

  it 'says ffmpeg is not installed, without asking the internet' do
    expect(raider('status')).to eq(["ffmpeg 7.1: not installed\n", '', 0])
    expect(internet.requests).to be_empty
  end

  it 'names an ffmpeg given by RAIDER_FFMPEG_PATH, and installs nothing' do
    own = script('my-ffmpeg')
    expect(raider('status', 'RAIDER_FFMPEG_PATH' => own)).to eq(["ffmpeg (RAIDER_FFMPEG_PATH): #{own}\n", '', 0])
    expect(raider('install', 'RAIDER_FFMPEG_PATH' => own)).to eq(["#{own}\n", '', 0])
    expect(internet.requests).to be_empty
  end

  it 'warns about a RAIDER_FFMPEG_PATH that cannot be run' do
    out, err, = raider('status', 'RAIDER_FFMPEG_PATH' => script('plain-file', 0o644))
    expect(out).to eq("ffmpeg 7.1: not installed\n")
    expect(err).to eq("[video] RAIDER_FFMPEG_PATH is not an executable file; ignoring\n")
  end

  it 'removes a cached ffmpeg that is not the released one' do
    FileUtils.mkdir_p(File.dirname(cached))
    FileUtils.cp(script('tampered'), cached)
    out, err, = raider('status')
    expect(out).to eq("ffmpeg 7.1: not installed\n")
    expect(err).to eq("[video] cached ffmpeg failed checksum; video disabled\n")
    expect(File.exist?(cached)).to be(false)
  end

  it 'follows the redirect, discards a download with the wrong checksum and leaves no cache' do
    internet.routes = { url => [302, { 'Location' => elsewhere }, ''], elsewhere => [200, {}, 'not ffmpeg'] }
    expect(raider('install')).to eq(['', "[video] ffmpeg checksum mismatch for #{url}; download discarded\n", 1])
    expect(internet.requests).to eq([url, elsewhere])
    expect(File.exist?(cache)).to be(false)
  end

  {
    'the release is missing' => [[404, {}, ''], 'download failed: HTTP 404'],
    'a redirect names no address' => [[302, {}, ''], 'redirect without Location header'],
    'the answer is far too big' => [[200, { 'Content-Length' => 70_000_000 }, ''], 'download larger than 67108864 bytes'],
    'it is redirected to plain http' => [[302, { 'Location' => 'http://files.example.test/x' }, ''],
                                         'refusing non-https url: http://files.example.test/x']
  }.each do |situation, (answer, reason)|
    it "fails with the reason when #{situation}" do
      internet.routes = { url => answer }
      expect(raider('install')).to eq(['', "[video] ffmpeg download failed: #{reason}\n", 1])
      expect(File.exist?(cache)).to be(false)
    end
  end

  it 'gives up on a redirect that goes round' do
    internet.routes = { url => [302, { 'Location' => url }, ''] }
    expect(raider('install')).to eq(['', "[video] ffmpeg download failed: too many redirects\n", 1])
    expect(internet.requests.size).to eq(6)
  end

  it 'switches failure videos off and on in config.yml, keeping the rest' do
    FileUtils.mkdir_p(File.join(dir, 'config'))
    config = File.join(dir, 'config', 'config.yml')
    File.write(config, { 'browser' => 'chrome', 'video' => { 'fps' => 7 } }.to_yaml)
    expect(raider('off').last).to eq(0)
    expect(YAML.load_file(config)).to eq('browser' => 'chrome', 'video' => { 'fps' => 7, 'enabled' => false })
    expect(raider('on').last).to eq(0)
    expect(YAML.load_file(config)['video']).to eq('fps' => 7, 'enabled' => true)
  end

  it 'refuses an unknown action' do
    out, err, code = raider('delete')
    expect([out, code]).to eq(['', 1])
    expect(err).to include("Unknown video command 'delete'. Use install|status|on|off")
  end
end
# rubocop:enable RSpec/MultipleMemoizedHelpers
