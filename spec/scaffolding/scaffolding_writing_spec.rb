# frozen_string_literal: true

require 'fileutils'
require 'tmpdir'
require_relative '../../lib/scaffolding/scaffolding'

# The file writer alone: what it is told about the project and what the user answers are stand-ins
RSpec.describe Scaffolding do
  around do |example|
    Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
  end

  before do
    allow(ScaffoldProjectDetector).to receive_messages(detect_automation: 'selenium', config: {})
  end

  def write_page(name)
    expect { described_class.new([name]).generate_page }.to output.to_stdout
  end

  it 'asks before it replaces a page, and keeps the page on no' do
    write_page('cart')
    File.write('page_objects/pages/cart.rb', '# written by hand')
    allow(Thor::LineEditor).to receive(:readline).and_return('n')

    write_page('cart')

    expect(Thor::LineEditor).to have_received(:readline).with(a_string_including('Overwrite'), anything)
    expect(File.read('page_objects/pages/cart.rb')).to eq('# written by hand')
  end

  it 'keeps the words of a name that starts with capitals apart' do
    write_page('APIPage')
    write_page('HTMLParser')

    expect(Dir.children('page_objects/pages').sort).to eq(%w[api.rb html_parser.rb])
    expect(File.read('page_objects/pages/html_parser.rb')).to include('class HtmlParserPage < Page')
  end

  it 'names a component and a page from a typed name' do
    expect { described_class.new(['MainMenu']).generate_component }.to output.to_stdout
    write_page(' login_test ')

    expect(Dir.children('page_objects/components')).to eq(['main_menu.rb'])
    expect(Dir.children('page_objects/pages')).to eq(['login.rb'])
  end

  { 'Step2Page' => 'step2.rb', 'Admin::UserList' => 'admin/user_list.rb' }.each do |typed, file|
    it "writes #{typed} to #{file}" do
      write_page(typed)

      expect(File).to exist("page_objects/pages/#{file}")
    end
  end

  it 'joins the words of a folder in the module name' do
    write_page('admin_panel/users')

    expect(File.read('page_objects/pages/admin_panel/users.rb')).to include('module AdminPanel')
  end

  it 'writes valid Ruby when the path to the page holds a quote' do
    allow(ScaffoldProjectDetector).to receive(:config).and_return('page_path' => "bob's pages")
    FileUtils.mkdir_p("bob's pages")
    File.write("bob's pages/cart_page.rb", '')

    expect { described_class.new(['cart']).generate_spec }.to output.to_stdout

    expect(RubyVM::InstructionSequence.compile_file('spec/cart_page_spec.rb')).to be_truthy
  end
end

# What the writer is told about a project, read from real files
RSpec.describe ScaffoldProjectDetector do
  around do |example|
    Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
  end

  it 'finds the automation gem in either kind of quotes' do
    expect([%(gem 'appium_lib'), %(gem "appium_lib")].map { |line| described_class.detect_automation(line) })
      .to eq(%w[appium appium])
  end

  it 'reads a config that holds a symbol' do
    Dir.mkdir('config')
    File.write('config/config.yml', 'browser: :chrome')

    expect(described_class.config).to eq('browser' => :chrome)
  end
end
