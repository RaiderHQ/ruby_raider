# frozen_string_literal: true

require 'fileutils'
require 'yaml'
require_relative '../../lib/ruby_raider'

RSpec.describe UtilityCommands do
  let(:tmp_dir) { 'tmp_utility_commands_test' }

  before do
    FileUtils.mkdir_p("#{tmp_dir}/config")
    Dir.chdir(tmp_dir)
    File.write('config/config.yml', "browser: chrome\ntimeout: 10\n")
    Utilities.instance_variable_set(:@config, nil)
  end

  after do
    Dir.chdir('..')
    FileUtils.rm_rf(tmp_dir)
    Utilities.instance_variable_set(:@config, nil)
  end

  describe 'strict' do
    it 'writes strict: false for off' do
      described_class.new.invoke(:strict, nil, %w[off])
      expect(YAML.load_file('config/config.yml')['strict']).to be false
    end

    it 'writes strict: true for on' do
      described_class.new.invoke(:strict, nil, %w[on])
      expect(YAML.load_file('config/config.yml')['strict']).to be true
    end
  end

  describe 'actionability' do
    it 'writes actionability: true for on' do
      described_class.new.invoke(:actionability, nil, %w[on])
      expect(YAML.load_file('config/config.yml')['actionability']).to be true
    end

    it 'writes actionability: false for off' do
      described_class.new.invoke(:actionability, nil, %w[off])
      expect(YAML.load_file('config/config.yml')['actionability']).to be false
    end
  end

  describe 'timeout' do
    def saved
      YAML.load_file('config/config.yml')['timeout']
    end

    { '20' => 20, '0' => 0, '2.5' => 2.5, '.5' => 0.5, '007' => 7 }.each do |typed, seconds|
      it "saves #{typed} as #{seconds}" do
        described_class.start(['timeout', typed])
        expect(saved).to eql(seconds)
      end
    end

    ['-5', '-0.5', '10s', 'abc', '', ' ', '2,5', '1e3', '0x10', 'Infinity', 'NaN', "5\n", "#{'9' * 400}.0"].each do |typed|
      it "rejects #{typed[0, 20].inspect}, says what to type and keeps the saved timeout" do
        message = "Invalid timeout #{typed.inspect}. Use a number of seconds, 0 or more, for example 10 or 2.5\n"
        expect { described_class.start(['timeout', typed]) }
          .to output(message).to_stderr.and raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
        expect(saved).to eq(10)
      end
    end

    it 'says in its help that the time is in seconds and that 0 means no waiting' do
      expect { described_class.start(%w[help timeout]) }
        .to output(/in seconds.*0 means no waiting/m).to_stdout
    end
  end

  describe 'help' do
    it 'lists both toggles' do
      expect { described_class.start(%w[help]) }
        .to output(%r{actionability \[on/off\].*strict \[on/off\]}m).to_stdout
    end
  end
end
