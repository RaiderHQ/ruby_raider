# frozen_string_literal: true

require_relative '../support/command_world'
require_relative '../support/local_github'
require_relative '../../lib/utilities/desktop_downloader'

# The real downloader and the real command against a server on this computer
RSpec.describe DesktopDownloader do # rubocop:disable RSpec/FilePath
  include CommandWorld

  let(:github) { LocalGitHub.new }
  let(:file) do
    { 'mac_arm' => 'Raider-Desktop.dmg', 'mac_intel' => 'Raider-Desktop.dmg',
      'windows' => 'Raider-Desktop-setup.exe' }.fetch(described_class.platform, 'Raider-Desktop.AppImage')
  end
  let(:target) { File.join(world, 'saved') }

  around do |example|
    port = ENV.fetch('RAIDER_TEST_GITHUB_PORT', nil)
    ENV['RAIDER_TEST_GITHUB_PORT'] = github.port.to_s
    described_class.clear_cache
    example.run
  ensure
    ENV['RAIDER_TEST_GITHUB_PORT'] = port
    github.stop
    described_class.clear_cache
  end

  def download = raider('utility', 'desktop', '--path', target)

  it 'downloads the file for this computer, whole' do
    github.release

    code, out = download

    expect(code).to eq(0)
    expect(out).to include('9.8.7 available', '100.0% (0.1/0.1 MB)', 'downloaded successfully')
    expect(File.binread(File.join(target, file))).to eq(LocalGitHub::BODY)
    expect(github.requests).to eq([LocalGitHub::API, "/download/#{file}"])
  end

  it 'takes -p for the folder' do
    github.release

    raider('utility', 'desktop', '-p', target)

    expect(File.binread(File.join(target, file))).to eq(LocalGitHub::BODY)
  end

  it 'leaves one whole file after downloading twice' do
    github.release

    2.times { download }

    expect(File.binread(File.join(target, file))).to eq(LocalGitHub::BODY)
  end

  it 'follows a redirect to the file' do
    github.release
    github.redirect("/download/#{file}", '/cdn/app')
    github.on('/cdn/app', body: 'moved app')

    download

    expect(File.read(File.join(target, file))).to eq('moved app')
  end

  it 'stops after too many redirects' do
    github.release
    github.redirect("/download/#{file}", "/download/#{file}")

    expect { download }.to raise_error('Too many redirects')
    expect(github.requests.count("/download/#{file}")).to eq(5)
    expect(File).not_to exist(File.join(target, file))
  end

  it 'fails with the status when the file is missing' do
    github.release
    github.on("/download/#{file}", status: 404)

    expect { download }.to raise_error('Download failed: 404 Not Found')
    expect(File).not_to exist(File.join(target, file))
  end

  it 'says GitHub is out of reach when it answers with an error' do
    github.on(LocalGitHub::API, status: 500)

    _, out = download

    expect(out).to include('Could not reach GitHub releases')
    expect(Dir).not_to exist(target)
  end

  it 'says so when there is no connection' do
    github.stop

    _, out = download

    expect(out).to include('Failed to check releases', 'Could not reach GitHub releases')
    expect(Dir).not_to exist(target)
  end

  it 'saves nothing when the release has no version for this computer' do
    github.release(['source.zip'])

    _, out = download

    expect(out).to include('No desktop release found for your platform')
    expect(Dir).not_to exist(target)
    expect(github.requests).to eq([LocalGitHub::API])
  end
end
