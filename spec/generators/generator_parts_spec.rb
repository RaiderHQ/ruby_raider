# frozen_string_literal: true

require 'tmpdir'
require_relative '../../lib/generators/invoke_generators'

# The generators one at a time, writing into a folder of their own
RSpec.describe InvokeGenerators do # rubocop:disable RSpec/FilePath
  around do |example|
    Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
  end

  def files = Dir.glob('**/*', File::FNM_DOTMATCH).select { |f| File.file?(f) }.sort

  def run(generator, *args)
    expect { generator.new(args).invoke_all }.to output.to_stdout
  end

  it 'writes only the Azure pipeline for azure' do
    run(AzureGenerator, 'selenium', 'rspec', 'shop', 'azure')

    expect(files).to eq(['shop/azure-pipelines.yml'])
    expect(File.read('shop/azure-pipelines.yml')).to include('rspec')
  end

  it 'writes no Azure pipeline without azure' do
    AzureGenerator.new(%w[selenium rspec shop]).invoke_all

    expect(files).to be_empty
  end

  it 'keeps empty folders for pages and components in a web skeleton' do
    run(AutomationGenerator, 'selenium', 'rspec', 'shop', 'no_examples')

    expect(files).to eq(%w[shop/page_objects/abstract/component.rb shop/page_objects/abstract/page.rb
                           shop/page_objects/components/.keep shop/page_objects/pages/.keep])
  end

  it 'keeps an empty spec folder in a skeleton' do
    run(RspecGenerator, 'selenium', 'rspec', 'shop', 'no_examples')

    expect(files).to eq(['shop/spec/.keep'])
  end

  it 'writes the accessibility spec only with axe' do
    run(RspecGenerator, 'selenium', 'rspec', 'shop', 'axe_addon')

    expect(files).to eq(%w[shop/spec/accessibility_spec.rb shop/spec/login_page_spec.rb])
  end

  it 'gives the accessibility gems to a web project only' do
    %w[selenium ios].each do |automation|
      expect { described_class.generate_framework(automation:, name: automation, accessibility: true) }
        .to output.to_stdout
    end

    expect(File.read('selenium/Gemfile')).to include('axe-core-rspec')
    expect(File.read('ios/Gemfile')).not_to include('axe')
  end

  it 'writes the iOS driver and the Appium gem for an iOS project' do
    expect { described_class.generate_framework(automation: 'ios', name: 'phone') }.to output.to_stdout

    expect(YAML.load_file('phone/config/capabilities.yml').dig('appium:options', 'automationName')).to eq('XCUITest')
    expect(File.read('phone/Gemfile')).to include("gem 'appium_lib'")
  end

  it 'refuses an unknown CI provider before writing anything' do
    expect { described_class.generate_framework(automation: 'selenium', name: 'shop', ci: 'jenkins') }
      .to raise_error(Thor::Error, 'ci must be github or azure')
    expect(files).to be_empty
  end

  it 'says that mobile projects have no Azure pipeline yet' do
    expect { described_class.print_mobile_azure_notice(ci: 'azure', automation: 'ios') }
      .to output(/not available yet/).to_stdout
    expect { described_class.print_mobile_azure_notice(ci: 'azure', automation: 'selenium') }.not_to output.to_stdout
  end

  describe 'partials' do
    let(:host) do
      Class.new do
        include TemplateRenderer

        def self.source_paths = ["#{Dir.pwd}/templates"]
      end
    end

    before { FileUtils.mkdir_p('templates/common/partials') }

    def write(text) = File.write('templates/common/partials/note.tt', text)

    it 'renders one, stripped when asked' do
      write("  <%= 1 + 1 %>  \n")

      expect(host.new.partial('note', strip: true)).to eq('2')
      expect(host.new.partial('note', trim: false)).to eq("  2  \n")
    end

    it 'renders the new text after the file changes' do
      write('old')
      host.new.partial('note')
      write('new')
      File.utime(Time.now + 5, Time.now + 5, 'templates/common/partials/note.tt')

      expect(host.new.partial('note')).to eq('new')
    end

    it 'names a partial that does not exist and where it looked' do
      expect { host.new.partial('nowhere') }.to raise_error(TemplateRenderer::TemplateNotFoundError) do |error|
        expect(error.message).to include("Partial 'nowhere' not found", "#{Dir.pwd}/templates")
      end
    end

    it 'names the partial that fails to render, with the reason' do
      write('<% raise ArgumentError, "broken here" %>')

      expect { host.new.partial('note') }.to raise_error(TemplateRenderer::TemplateRenderError) do |error|
        expect(error.message).to include("Error rendering partial 'note'", 'ArgumentError: broken here')
      end
    end

    it 'clears the cache of the class and its subclasses, and counts both' do
      write('text')
      child = Class.new(host)
      host.new.partial('note')
      child.new.partial('note')

      expect(host.template_cache_stats[:size]).to eq(2)
      host.clear_template_cache
      expect(host.template_cache_stats[:size]).to eq(0)
    end
  end
end
