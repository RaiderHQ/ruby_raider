# frozen_string_literal: true

require 'tmpdir'
require_relative '../../lib/utilities/utilities'

# What each setting leaves in config/config.yml
RSpec.describe Utilities do # rubocop:disable RSpec/FilePath
  around do |example|
    Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
  end

  before { Dir.mkdir('config') }

  def write(yaml) = File.write('config/config.yml', yaml)
  def config = YAML.load_file('config/config.yml')

  { page_path: 'pages', spec_path: 'specs', helper_path: 'support', url: 'http://shop.test/', platform: 'ios' }
    .each do |key, value|
      it "writes #{key} and keeps the rest" do
        write("browser: chrome\n")

        described_class.public_send(:"#{key}=", value)

        expect(config).to eq('browser' => 'chrome', key.to_s => value)
      end
    end

  it 'writes the timeout as a number' do
    write("browser: chrome\n")

    described_class.timeout = '25'

    expect(config['timeout']).to eq(25)
  end

  it 'starts a config file when there is none' do
    described_class.url = 'http://shop.test/'

    expect(config).to eq('url' => 'http://shop.test/')
  end

  %w[video trace].each do |section|
    it "switches #{section} and keeps its other settings" do
      write("#{section}:\n  enabled: true\n  size: 3\n")

      described_class.public_send(:"#{section}_enabled=", false)

      expect(config[section]).to eq('enabled' => false, 'size' => 3)
    end

    it "replaces a #{section} entry that is not a section" do
      write("#{section}: yes\n")

      described_class.public_send(:"#{section}_enabled=", true)

      expect(config[section]).to eq('enabled' => true)
    end
  end

  it 'gives chrome the options when no browser is set' do
    write("url: x\n")

    described_class.browser_options = %w[headless]

    expect(config['browser_arguments']).to eq('chrome' => %w[headless])
  end

  it 'empties the chrome options when no browser is set' do
    write("url: x\n")

    described_class.delete_browser_options

    expect(config['browser_arguments']).to eq('chrome' => [])
  end

  describe 'running the tests' do
    before { allow(described_class).to receive(:system) }

    it 'runs rspec on spec/' do
      described_class.run

      expect(described_class).to have_received(:system).with('rspec spec/ ')
    end

    it 'runs parallel_rspec on spec/' do
      described_class.parallel_run

      expect(described_class).to have_received(:system).with('parallel_rspec spec/ ')
    end
  end
end
