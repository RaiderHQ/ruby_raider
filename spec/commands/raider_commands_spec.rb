# frozen_string_literal: true

require 'rspec'
require_relative '../../lib/ruby_raider'

# Command specs are grouped by CLI area under spec/commands, not by constant path
RSpec.describe RubyRaider::Raider do # rubocop:disable RSpec/FilePath
  describe 'new command' do
    context 'with parameters' do
      it 'calls InvokeGenerators.generate_framework with parsed hash' do
        allow(InvokeGenerators).to receive(:generate_framework)

        described_class.new.invoke(:new, nil, %w[my_project -p framework:rspec automation:selenium])

        expect(InvokeGenerators).to have_received(:generate_framework).with(
          hash_including(framework: 'rspec', automation: 'selenium', name: 'my_project')
        )
      end

      it 'passes examples:false through as false' do
        allow(InvokeGenerators).to receive(:generate_framework)

        described_class.new.invoke(:new, nil, %w[my_project -p framework:rspec automation:selenium examples:false])

        expect(InvokeGenerators).to have_received(:generate_framework).with(hash_including(examples: false))
      end

      it 'keeps the examples by default' do
        allow(InvokeGenerators).to receive(:generate_framework)

        described_class.new.invoke(:new, nil, %w[my_project -p framework:rspec automation:selenium])

        expect(InvokeGenerators).to have_received(:generate_framework).with(hash_excluding(:examples))
      end

      it 'accepts examples:FALSE in any case as false' do
        allow(InvokeGenerators).to receive(:generate_framework)

        described_class.new.invoke(:new, nil, %w[my_project -p framework:rspec automation:selenium examples:FALSE])

        expect(InvokeGenerators).to have_received(:generate_framework).with(hash_including(examples: false))
      end

      it 'accepts examples:True in any case as true' do
        allow(InvokeGenerators).to receive(:generate_framework)

        described_class.new.invoke(:new, nil, %w[my_project -p framework:rspec automation:selenium examples:True])

        expect(InvokeGenerators).to have_received(:generate_framework).with(hash_including(examples: true))
      end

      it 'rejects any other examples value before generating' do
        allow(InvokeGenerators).to receive(:generate_framework)

        expect { described_class.new.invoke(:new, nil, %w[my_project -p framework:rspec automation:selenium examples:no]) }
          .to raise_error(Thor::Error, 'Invalid examples "no". Allowed values: true, false')
        expect(InvokeGenerators).not_to have_received(:generate_framework)
      end

      it 'keeps the examples for true' do
        allow(InvokeGenerators).to receive(:generate_framework)

        described_class.new.invoke(:new, nil, %w[my_project -p framework:rspec automation:selenium examples:true])

        expect(InvokeGenerators).to have_received(:generate_framework).with(hash_including(examples: true))
      end
    end

    context 'without parameters' do
      it 'calls MenuGenerator.generate_choice_menu' do
        menu = instance_double(MenuGenerator, generate_choice_menu: nil)
        allow(MenuGenerator).to receive(:new).and_return(menu)

        described_class.new.invoke(:new, nil, %w[my_project])

        expect(menu).to have_received(:generate_choice_menu)
      end
    end
  end

  # In this process: a menu that starts after all would wait for a key and never end
  describe 'new with a help option' do
    before do
      allow(MenuGenerator).to receive(:new).and_raise('started the menu')
      allow(InvokeGenerators).to receive(:generate_framework).and_raise('created a project')
    end

    ['new --help', 'new -h', 'n --help', 'new my_project --help', 'new my_project -p framework:rspec automation:selenium -h'].each do |line|
      it "shows the help for #{line}" do
        expect { described_class.start(line.split) }
          .to output(/\AUsage:.*new \[PROJECT_NAME\].*--parameters.*--accessibility/m).to_stdout
      end
    end
  end

  describe 'version command' do
    it 'outputs the version from lib/version' do
      expected_version = File.read(File.expand_path('../../lib/version', __dir__)).strip
      expect { described_class.new.invoke(:version) }.to output(/#{Regexp.escape(expected_version)}/).to_stdout
    end
  end

  describe 'subcommand aliases' do
    it 'maps n to new' do
      expect(described_class.map['n']).to eq('new')
    end

    it 'maps v to version' do
      expect(described_class.map['v']).to eq('version')
    end

    it 'maps g to generate' do
      expect(described_class.map['g']).to eq('generate')
    end

    it 'maps u to utility' do
      expect(described_class.map['u']).to eq('utility')
    end
  end

  describe 'registered subcommands' do
    let(:subcommands) { described_class.subcommands }

    it 'includes generate' do
      expect(subcommands).to include('generate')
    end

    it 'includes utility' do
      expect(subcommands).to include('utility')
    end
  end

  describe 'CLI exit status' do
    require 'open3'
    require 'tmpdir'

    let(:raider_bin) { File.expand_path('../../bin/raider', __dir__) }

    def run_raider(*args, chdir: Dir.pwd, env: {})
      Open3.capture3(env, RbConfig.ruby, raider_bin, *args, chdir:)
    end

    it 'exits non-zero for an unknown command' do
      _out, err, status = run_raider('u', 'debug', 'on')

      expect(status.exitstatus).not_to eq(0)
      expect(err).to include('Could not find command "debug"')
    end

    it 'exits zero for version' do
      _out, _err, status = run_raider('version')

      expect(status.exitstatus).to eq(0)
    end

    it 'rejects an unknown framework without creating the project' do
      Dir.mktmpdir do |dir|
        out, err, status = run_raider('new', 'x', '-p', 'framework:minitest', 'automation:selenium', chdir: dir)

        expect(status.exitstatus).not_to eq(0)
        expect(out + err).to include('framework', 'rspec')
        expect(out + err).not_to include('cucumber')
        expect(File.exist?(File.join(dir, 'x'))).to be(false)
      end
    end

    it 'rejects an unknown automation without creating the project' do
      Dir.mktmpdir do |dir|
        out, err, status = run_raider('new', 'x', '-p', 'framework:rspec', 'automation:playwright', chdir: dir)

        expect(status.exitstatus).not_to eq(0)
        expect(out + err).to include('automation', 'selenium', 'cross_platform')
        expect(File.exist?(File.join(dir, 'x'))).to be(false)
      end
    end

    it 'rejects automation:appium and points to the mobile platforms' do
      Dir.mktmpdir do |dir|
        out, err, status = run_raider('new', 'x', '-p', 'framework:rspec', 'automation:appium', chdir: dir)

        expect(status.exitstatus).not_to eq(0)
        expect(out + err).to include('automation', 'ios', 'android', 'cross_platform')
        expect(File.exist?(File.join(dir, 'x'))).to be(false)
      end
    end

    it 'exits 1 with the Invalid automation message for automation:watir and creates nothing' do
      Dir.mktmpdir do |dir|
        out, err, status = run_raider('new', 'x', '-p', 'framework:rspec', 'automation:watir', chdir: dir)

        expect(status.exitstatus).to eq(1)
        expect(out + err).to include('Invalid automation "watir"')
        expect(File.exist?(File.join(dir, 'x'))).to be(false)
      end
    end

    describe 'raider new under a US-ASCII locale' do
      # macOS gives GUI apps no LANG, so a shell spawned by the desktop runs Ruby with a US-ASCII
      # default_external; the templates hold UTF-8 bytes and must still render. The generated README holds
      # an ellipsis, so the rendered file proves the bytes came through. RUBYOPT is unset so a
      # -E or -K flag from the outer environment cannot hide the locale.
      { 'LC_ALL=C' => { 'LANG' => nil, 'LC_CTYPE' => nil, 'LC_ALL' => 'C', 'RUBYOPT' => nil },
        'no locale variables' => { 'LANG' => nil, 'LC_CTYPE' => nil, 'LC_ALL' => nil, 'RUBYOPT' => nil } }
        .each do |label, env|
        it "renders the config under #{label}" do
          Dir.mktmpdir do |dir|
            _out, err, status = run_raider('new', 'x', '-p', 'framework:rspec', 'automation:selenium',
                                           chdir: dir, env:)

            expect(err).not_to include('invalid multibyte')
            expect(status.exitstatus).to eq(0)
            readme = File.read(File.join(dir, 'x/Readme.md'), encoding: 'UTF-8')
            expect(readme).to include("`expect { account_page.welcome_message }.to have_text(\u2026)`")
            config = File.read(File.join(dir, 'x/config/config.yml'), encoding: 'UTF-8')
            expect(YAML.safe_load(config, permitted_classes: [Symbol])['url']).to include('http')
          end
        end
      end
    end
  end
end
