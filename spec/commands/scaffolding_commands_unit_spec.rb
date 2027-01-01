# frozen_string_literal: true

require_relative '../../lib/commands/scaffolding_commands'

# Each command alone: the file writer and the project detector are stand-ins
RSpec.describe ScaffoldingCommands do
  let(:writer) do
    instance_double(Scaffolding, generate_page: nil, generate_spec: nil, generate_helper: nil, generate_component: nil)
  end

  before do
    allow(Scaffolding).to receive(:new).and_return(writer)
    allow(ScaffoldProjectDetector).to receive_messages(config_path: nil, validate_project: [],
                                                       read_gemfile: "gem 'selenium-webdriver'",
                                                       detect_automation: 'selenium')
  end

  %w[page spec helper component].each do |type|
    describe type do
      it "writes a #{type} where the config says" do
        allow(ScaffoldProjectDetector).to receive(:config_path).with(type).and_return('from/config')

        described_class.start([type, 'cart'])

        expect(Scaffolding).to have_received(:new).with(['cart', 'from/config'])
        expect(writer).to have_received(:"generate_#{type}")
      end

      it 'prefers --path to the config' do
        described_class.start([type, 'cart', '--path', 'asked/for'])

        expect(Scaffolding).to have_received(:new).with(['cart', 'asked/for'])
        expect(ScaffoldProjectDetector).not_to have_received(:config_path)
      end
    end
  end

  describe 'scaffold' do
    it 'writes a spec and a page for every name' do
      described_class.start(%w[scaffold cart user])

      expect(Scaffolding).to have_received(:new).with(['cart', nil]).twice
      expect(Scaffolding).to have_received(:new).with(['user', nil]).twice
      expect(writer).to have_received(:generate_spec).twice
      expect(writer).to have_received(:generate_page).twice
    end

    it 'says nothing in a project it understands' do
      expect { described_class.start(%w[scaffold cart]) }.not_to output.to_stdout
    end

    it 'passes on what is wrong with the project' do
      allow(ScaffoldProjectDetector).to receive(:validate_project).and_return(['no config here'])

      expect { described_class.start(%w[scaffold cart]) }.to output(/Warning: no config here/).to_stdout
    end

    it 'warns that there is no Gemfile' do
      allow(ScaffoldProjectDetector).to receive(:read_gemfile).and_return('')

      expect { described_class.start(%w[scaffold cart]) }.to output(/No Gemfile found/).to_stdout
    end
  end
end
