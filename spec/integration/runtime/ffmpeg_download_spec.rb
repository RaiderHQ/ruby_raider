# frozen_string_literal: true

# rubocop:disable RSpec/MultipleExpectations, RSpec/MultipleMemoizedHelpers
require 'digest'
require 'json'
require 'open3'
require 'rbconfig'
require 'tmpdir'
require_relative '../../runtime/support/stand_in_internet'

# A project loads 'ruby_raider/ffmpeg' on its own and downloads over real HTTPS, here from a stand-in for the
# internet. The released binaries cannot be had offline, so the manifest names the stand-in's own file.
describe 'Downloading ffmpeg for failure videos' do
  let(:dir) { Dir.mktmpdir('raider-ffmpeg-download') }
  let(:ensure_it) { 'RubyRaider::Ffmpeg.ensure!(manifest:, platform:, warn:)' }
  let(:resolve_it) { 'RubyRaider::Ffmpeg.resolve(manifest:, platform:, warn:)' }
  let(:installed) { File.join(dir, 'cache', 'ffmpeg', '9.9', 'ffmpeg') }
  let(:binary) { "#!/bin/sh\necho ffmpeg\n" }
  let(:url) { 'https://files.example.test/ffmpeg' }
  let(:internet) { Raider::Spec::StandInInternet.new(url => [200, {}, binary]) }

  after do
    internet.close
    FileUtils.rm_rf(dir)
  end

  # Runs the code in a process of its own with the real library; prints what it returns and what it warned.
  def run(code, platform: 'linux-x64', sha: Digest::SHA256.hexdigest(binary), env: {})
    script = <<~RUBY
      require 'json'
      require 'ruby_raider/ffmpeg'
      manifest = { version: '9.9', assets: { 'linux-x64' => { url: #{url.dump}, sha256: #{sha.inspect} } } }
      platform = #{platform.dump}
      warnings = []
      warn = ->(message) { warnings << message }
      result = #{code}
      puts JSON.generate([result, warnings])
    RUBY
    own = internet.env.merge('RAIDER_CACHE_DIR' => File.join(dir, 'cache'), 'RAIDER_FFMPEG_PATH' => nil).merge(env)
    out, err, status = Open3.capture3(own, RbConfig.ruby, '-I', File.expand_path('../../../lib', __dir__), '-e', script)
    expect(status).to be_success, err
    JSON.parse(out)
  end

  it 'installs an executable once, then uses it without the internet' do
    expect(run(ensure_it)).to eq([installed, []])
    expect([File.binread(installed), File.executable?(installed)]).to eq([binary, true])
    expect(Dir.children(File.dirname(installed))).to eq(['ffmpeg'])
    expect(run(ensure_it)).to eq([installed, []])
    expect(run("[#{resolve_it}, #{resolve_it}]")).to eq([[installed, installed], []])
    expect(internet.requests).to eq([url])
  end

  it 'installs nothing that does not match the checksum' do
    expect(run(ensure_it, sha: '0' * 64)).to eq([nil, ["ffmpeg checksum mismatch for #{url}; download discarded"]])
    expect(File.exist?(File.join(dir, 'cache'))).to be(false)
  end

  it 'says when there is nothing to download, without asking the internet' do
    expect(run(ensure_it, platform: 'darwin-x64')).to eq([nil, ['no ffmpeg build for this platform (darwin-x64)']])
    expect(run(ensure_it, sha: nil)).to eq([nil, ['ffmpeg build not published yet']])
    ask = "[RubyRaider::Ffmpeg.obtainable?(manifest:, platform:), RubyRaider::Ffmpeg.obtainable?(manifest:, platform: 'darwin-x64')]"
    expect(run(ask)).to eq([[true, false], []])
    expect(internet.requests).to be_empty
  end

  it 'keeps the cache under the home folder, or LOCALAPPDATA on Windows' do
    env = { 'RAIDER_CACHE_DIR' => nil, 'HOME' => dir, 'LOCALAPPDATA' => File.join(dir, 'local') }
    paths = '%w[linux-x64 windows-x64].map { |name| RubyRaider::Ffmpeg.cached_path(manifest:, platform: name) }'
    expect(run(paths, env:).first).to eq([File.join(dir, '.cache', 'raider', 'ffmpeg', '9.9', 'ffmpeg'),
                                          File.join(dir, 'local', 'raider', 'ffmpeg', '9.9', 'ffmpeg.exe')])
  end
end
# rubocop:enable RSpec/MultipleExpectations, RSpec/MultipleMemoizedHelpers
