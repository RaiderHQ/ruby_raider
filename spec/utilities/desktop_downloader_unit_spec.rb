# frozen_string_literal: true

require 'fileutils'
require 'stringio'
require 'tmpdir'
require_relative '../../lib/utilities/desktop_downloader'

# The downloader alone: the computer it runs on and the network are stand-ins
RSpec.describe DesktopDownloader do
  let(:release) do
    { 'tag_name' => 'v2.0.0',
      'assets' => %w[Raider.dmg Raider-setup.exe Raider.AppImage].map do |name|
        { 'name' => name, 'browser_download_url' => "https://files.test/#{name}" }
      end }
  end

  before { described_class.clear_cache }

  after { described_class.clear_cache }

  def computer(host_os, cpu = 'x86_64')
    stub_const('RbConfig::CONFIG', RbConfig::CONFIG.merge('host_os' => host_os, 'host_cpu' => cpu))
  end

  def reply(kind, code: '200', message: 'OK', body: '', headers: {})
    response = kind.new('1.1', code, message)
    headers.each { |key, value| response[key] = value }
    allow(response).to receive(:body).and_return(body)
    allow(response).to receive(:read_body) { |&block| body.chars.each_slice(4) { |part| block.call(part.join) } }
    response
  end

  def api(response)
    http = instance_double(Net::HTTP, 'use_ssl=': nil, 'open_timeout=': nil, 'read_timeout=': nil)
    allow(http).to receive(:get).and_return(response)
    allow(Net::HTTP).to receive(:new).with('api.github.com', 443).and_return(http)
    http
  end

  def api_with_release
    api(reply(Net::HTTPOK, body: JSON.generate(release)))
  end

  # Each download request gets the next of these
  def files(*responses)
    http = instance_double(Net::HTTP)
    allow(http).to receive(:request) { |_, &block| block.call(responses.shift) }
    allow(Net::HTTP).to receive(:start) { |*, &block| block.call(http) }
  end

  {
    %w[darwin23 arm64] => ['mac_arm', 'macOS (Apple Silicon)', 'Raider.dmg'],
    %w[darwin23 x86_64] => ['mac_intel', 'macOS (Intel)', 'Raider.dmg'],
    %w[mingw32 x86_64] => ['windows', 'Windows', 'Raider-setup.exe'],
    %w[linux-gnu x86_64] => ['linux_appimage', 'Linux (AppImage)', 'Raider.AppImage'],
    %w[darwin23 aarch64] => ['mac_arm', 'macOS (Apple Silicon)', 'Raider.dmg'],
    %w[mswin64 x86_64] => ['windows', 'Windows', 'Raider-setup.exe'],
    %w[cygwin x86_64] => ['windows', 'Windows', 'Raider-setup.exe'],
    %w[freebsd14 x86_64] => ['linux_appimage', 'Linux (AppImage)', 'Raider.AppImage']
  }.each do |(host_os, cpu), (platform, label, file)|
    it "picks #{file} on #{host_os} #{cpu}" do
      computer(host_os, cpu)
      api_with_release

      expect([described_class.platform, described_class.platform_display_name]).to eq([platform, label])
      expect(described_class.download_url).to eq("https://files.test/#{file}")
    end
  end

  # Releases carry other files too, with names close to the installer's
  { %w[darwin23 arm64] => 'Raider.dmg', %w[darwin23 x86_64] => 'Raider.dmg', %w[mingw32 x86_64] => 'Raider-setup.exe',
    %w[linux-gnu x86_64] => 'Raider.AppImage' }
    .each do |(host_os, cpu), installer|
      it "is not fooled by look-alike files on #{host_os} #{cpu}" do
        computer(host_os, cpu)
        names = %w[helper.exe Raider.dmg.blockmap Raider-setup.exe.blockmap Raider.AppImage.zsync]
        release['assets'] = [*names, installer].map { |name| { 'name' => name, 'browser_download_url' => name } }
        api_with_release

        expect(described_class.download_url).to eq(installer)
      end
    end

  { 'darwin23' => 'Raider.DMG', 'mingw32' => 'Raider-Setup.EXE', 'linux-gnu' => 'Raider.appimage' }
    .each do |host_os, installer|
      it "finds #{installer}, whatever the case of its name" do
        computer(host_os)
        release['assets'] = [{ 'name' => installer, 'browser_download_url' => installer }]
        api_with_release

        expect(described_class.download_url).to eq(installer)
      end
    end

  it 'asks GitHub once, however often the release is needed' do
    http = api_with_release

    2.times { described_class.latest_version }
    described_class.download_url

    expect(http).to have_received(:get).once
    expect(described_class.latest_version).to eq('v2.0.0')
  end

  it 'asks GitHub over HTTPS' do
    http = api_with_release

    described_class.latest_version

    expect(http).to have_received(:use_ssl=).with(true)
  end

  it 'does not wait for GitHub for ever' do
    http = api_with_release

    described_class.latest_version

    expect(http).to have_received(:open_timeout=).with(a_value_between(1, 60))
    expect(http).to have_received(:read_timeout=).with(a_value_between(1, 60))
  end

  it 'has no version when GitHub answers with an error' do
    api(reply(Net::HTTPInternalServerError, code: '500'))

    expect(described_class.latest_version).to be_nil
    expect(described_class.download_url).to be_nil
  end

  { Net::OpenTimeout => /GitHub API timed out/, SocketError => /Failed to check releases/ }.each do |error, warning|
    it "warns and has no version after #{error}" do
      allow(api(nil)).to receive(:get).and_raise(error, 'gone')

      expect { expect(described_class.latest_version).to be_nil }.to output(warning).to_stderr
    end
  end

  describe '.download' do
    let(:dir) { Dir.mktmpdir }

    after { FileUtils.rm_rf(dir) }

    before do
      computer('linux-gnu')
      api_with_release
    end

    def quietly
      original = [$stdout, $stderr]
      $stdout = StringIO.new
      $stderr = StringIO.new
      result = yield
      [result, $stdout.string, $stderr.string]
    ensure
      $stdout, $stderr = original
    end

    it 'writes the file, shows progress and returns where it is' do
      files(reply(Net::HTTPOK, body: 'the whole app', headers: { 'content-length' => '13' }))

      path, out, = quietly { described_class.download(File.join(dir, 'new')) }

      expect(path).to eq(File.join(dir, 'new', 'Raider.AppImage'))
      expect(File.binread(path)).to eq('the whole app')
      expect(out).to include('Downloading Raider Desktop (Raider.AppImage)...', "[#{'=' * 30}] 100.0%",
                             "\nDownloaded to: #{path}")
    end

    it 'shows how far it is, in bar, percent and megabytes' do
      response = reply(Net::HTTPOK, headers: { 'content-length' => (3 * 1_048_576).to_s })
      part = 'x' * 1_048_576
      allow(response).to receive(:read_body).and_yield(part).and_yield(part).and_yield(part)
      files(response)

      _, out, = quietly { described_class.download(dir) }

      expect(out).to include("\r  [#{'=' * 10}#{' ' * 20}] 33.3% (1.0/3.0 MB)",
                             "\r  [#{'=' * 20}#{' ' * 10}] 66.7% (2.0/3.0 MB)",
                             "\r  [#{'=' * 30}] 100.0% (3.0/3.0 MB)")
    end

    it 'does not wait for a download for ever' do
      files(reply(Net::HTTPOK, body: 'app'))

      quietly { described_class.download(dir) }

      expect(Net::HTTP).to have_received(:start)
        .with('files.test', 443, hash_including(open_timeout: a_value_between(1, 60), read_timeout: a_value_between(1, 120)))
    end

    it 'replaces an older download of the same name' do
      File.write(File.join(dir, 'Raider.AppImage'), 'an older, much longer file')
      files(reply(Net::HTTPOK, body: 'new app'))

      path, = quietly { described_class.download(dir) }

      expect(File.binread(path)).to eq('new app')
    end

    it 'shows no progress bar when the size is unknown' do
      files(reply(Net::HTTPOK, body: 'app'))

      _, out, = quietly { described_class.download(dir) }

      expect(out).not_to include('%')
    end

    it 'follows a redirect' do
      files(reply(Net::HTTPFound, code: '302', headers: { 'location' => 'https://cdn.test/app' }),
            reply(Net::HTTPOK, body: 'app'))

      path, = quietly { described_class.download(dir) }

      expect(File.read(path)).to eq('app')
      expect(Net::HTTP).to have_received(:start).with('cdn.test', 443, hash_including(use_ssl: true))
    end

    it 'gives up after five redirects' do
      files(*Array.new(6) { reply(Net::HTTPFound, code: '302', headers: { 'location' => 'https://cdn.test/app' }) })

      expect { quietly { described_class.download(dir) } }.to raise_error('Too many redirects')
      expect(Net::HTTP).to have_received(:start).exactly(5).times
    end

    it 'raises with the status when the file is refused, and leaves none' do
      files(reply(Net::HTTPNotFound, code: '404', message: 'Not Found'))

      expect { quietly { described_class.download(dir) } }.to raise_error('Download failed: 404 Not Found')
      expect(Dir.children(dir)).to be_empty
    end

    it 'saves to ~/Downloads by default' do
      downloads = File.join(dir, 'Downloads')
      Dir.mkdir(downloads)
      allow(File).to receive(:expand_path).and_call_original
      allow(File).to receive(:expand_path).with('~/Downloads').and_return(downloads)
      files(reply(Net::HTTPOK, body: 'app'))

      path, = quietly { described_class.download }

      expect(path).to eq(File.join(downloads, 'Raider.AppImage'))
    end

    it 'saves to the current folder when there is no ~/Downloads' do
      allow(File).to receive(:expand_path).and_call_original
      allow(File).to receive(:expand_path).with('~/Downloads').and_return(File.join(dir, 'none'))
      files(reply(Net::HTTPOK, body: 'app'))

      path, = Dir.chdir(dir) { quietly { described_class.download } }

      expect(File.basename(File.dirname(path))).to eq(File.basename(dir))
    end

    it 'warns and writes nothing when the release has no file for this computer' do
      release['assets'] = [{ 'name' => 'notes.txt' }]
      api_with_release

      path, _, warnings = quietly { described_class.download(dir) }

      expect(path).to be_nil
      expect(warnings).to include('No desktop release found for your platform')
      expect(Dir.children(dir)).to be_empty
    end

    it 'writes nothing when the release lists no files at all' do
      release.delete('assets')
      api_with_release

      path, = quietly { described_class.download(dir) }

      expect(path).to be_nil
    end
  end
end
