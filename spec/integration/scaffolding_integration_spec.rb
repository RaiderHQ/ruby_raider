# frozen_string_literal: true

require_relative '../support/command_world'

# `raider generate` in a project that `raider new` made
RSpec.describe ScaffoldingCommands do # rubocop:disable RSpec/FilePath
  include CommandWorld

  before do
    raider('new', 'shop', '-p', 'framework:rspec', 'automation:selenium')
    Dir.chdir('shop')
  end

  def generate(*args)
    code, out = raider('generate', *args)
    expect(code).to eq(0), out
    out
  end

  it 'writes a page, spec, helper and component where the project keeps them' do
    generate('page', 'CartPage')
    generate('spec', 'cart')
    generate('helper', 'cart')
    generate('component', 'menu')

    expect(File.read('page_objects/pages/cart.rb')).to include('class CartPage < Page', "'cart'",
                                                               "require_relative '../abstract/page'")
    expect(File.read('spec/cart_page_spec.rb')).to include("describe 'CartPage'", 'page.visit',
                                                           "require_relative '../page_objects/pages/cart'")
    expect(File.read('helpers/cart_helper.rb')).to include('module CartHelper')
    expect(File.read('page_objects/components/menu.rb')).to include('class Menu < Component', 'component.text')
    expect(ruby_files_with_syntax_errors('.')).to be_empty
  end

  it 'asks before it replaces a page written by hand, and keeps it on no' do
    generate('page', 'cart')
    File.write('page_objects/pages/cart.rb', '# written by hand')
    allow(Thor::LineEditor).to receive(:readline).and_return('n')

    generate('page', 'cart')

    expect(Thor::LineEditor).to have_received(:readline).with(a_string_including('Overwrite'), anything)
    expect(File.read('page_objects/pages/cart.rb')).to eq('# written by hand')
  end

  it 'keeps the words of a name that starts with capitals apart' do
    generate('page', 'APIPage')

    expect(File.read('page_objects/pages/api.rb')).to include('class ApiPage < Page')
    generate('page', 'HTMLParser')
    expect(File.read('page_objects/pages/html_parser.rb')).to include('class HtmlParserPage < Page')
  end

  it 'writes valid Ruby when the path to the page holds a quote' do
    raider('utility', 'path', "bob's pages")
    generate('page', 'cart')

    generate('spec', 'cart', '--path', 'spec')

    expect(File).to exist("bob's pages/cart_page.rb")
    expect(ruby_files_with_syntax_errors('spec')).to be_empty
  end

  it 'still writes a page when the config is empty' do
    File.write('config/config.yml', '')

    generate('page', 'cart')

    expect(File.read('page_objects/pages/cart.rb')).to include('class CartPage < Page')
  end

  it 'writes no browser code into a phone project' do
    Dir.chdir(world)
    raider('new', 'phone', '-p', 'framework:rspec', 'automation:ios')
    Dir.chdir('phone')

    generate('page', 'cart')
    generate('component', 'menu')

    expect(File.read('page_objects/pages/cart.rb')).not_to include('by_role')
    expect(File.read('page_objects/components/menu.rb')).not_to include('component.text')
  end

  def required_files_missing(file)
    File.read(file).scan(/^require_relative '(.+)'$/).flatten
        .reject { |path| File.file?("#{File.expand_path(path, File.dirname(file))}.rb") }
  end

  it 'names every kind of file the same way, however the name was typed' do
    generate('component', 'MainMenu')
    generate('helper', 'MainHelper')
    generate('page', 'checkout_test')
    generate('page', ' cart ')
    generate('spec', 'CheckoutSpec')
    generate('page', 'user_page')

    expect(Dir.children('page_objects/components')).to include('main_menu.rb')
    expect(File).to exist('helpers/main_helper.rb')
    expect(Dir.children('page_objects/pages')).to include('checkout.rb', 'cart.rb', 'user.rb')
    expect(File.read('page_objects/pages/checkout.rb')).to include('class CheckoutPage < Page')
    expect(File).to exist('spec/checkout_page_spec.rb')
  end

  it 'writes requires that point at real files, also for nested names' do
    generate('scaffold', 'admin/users')
    generate('component', 'admin/menu')

    %w[page_objects/pages/admin/users.rb spec/admin/users_page_spec.rb page_objects/components/admin/menu.rb]
      .each { |file| expect(required_files_missing(file)).to be_empty, file }
  end

  # Loads the file in a Ruby of its own, as a test run would, and asks for the constant
  def defines?(file, constant)
    lib = File.expand_path('../../lib', __dir__)
    system(RbConfig.ruby, '-I', lib, '-e', "require File.expand_path(#{file.dump}); #{constant}",
           out: File::NULL, err: File::NULL)
  end

  it 'gives a page in a two-word folder the name its spec asks for' do
    generate('scaffold', 'admin_panel/users')
    generate('helper', 'admin_panel/users')

    expect(File.read('spec/admin_panel/users_page_spec.rb')).to include('AdminPanel::UsersPage.new(driver)')
    expect(defines?('page_objects/pages/admin_panel/users.rb', 'AdminPanel::UsersPage')).to be(true)
    expect(defines?('helpers/admin_panel/users_helper.rb', 'AdminPanel::UsersHelper')).to be(true)
  end

  it 'splits a typed name after a digit, and at ::' do
    generate('scaffold', 'Step2Page')
    generate('page', 'Admin::UserList')

    expect(File).to exist('page_objects/pages/step2.rb')
    expect(File).to exist('spec/step2_page_spec.rb')
    expect(File).to exist('page_objects/pages/admin/user_list.rb')
  end

  it 'takes -p for --path on every kind of file' do
    %w[page spec helper component].each { |kind| generate(kind, 'cart', '-p', "my_#{kind}s") }

    expect(Dir['my_*/*'].sort)
      .to eq(%w[my_components/cart.rb my_helpers/cart_helper.rb my_pages/cart_page.rb my_specs/cart_spec.rb])
  end

  it 'requires a page kept behind a link from where the files really are' do
    FileUtils.mkdir_p(File.join(world, 'shared/deep/pages'))
    File.symlink(File.join(world, 'shared/deep/pages'), 'linked')
    raider('utility', 'path', 'linked')
    generate('page', 'cart')

    generate('spec', 'cart')

    expect(required_files_missing('spec/cart_page_spec.rb')).to be_empty
  end

  it 'requires the page from where a linked spec folder really is' do
    FileUtils.mkdir_p(File.join(world, 'shared/deep'))
    FileUtils.mv('spec', File.join(world, 'shared/deep/spec'))
    File.symlink(File.join(world, 'shared/deep/spec'), 'spec')
    generate('page', 'cart')

    generate('spec', 'cart')

    required = File.read('spec/cart_page_spec.rb')[/^require_relative '(.+)'$/, 1]
    expect(File).to exist("#{File.expand_path(required, File.realpath('spec'))}.rb")
  end

  it 'writes a spec that opens its page, with a test still to write' do
    generate('spec', 'cart')

    expect(File.read('spec/cart_page_spec.rb'))
      .to include('let(:page) { CartPage.new(driver) }', 'before { page.visit }', "pending 'implement test'")
  end

  it 'gives a nested page its address and the locator example' do
    generate('page', 'admin/UserList')

    expect(File.read('page_objects/pages/admin/user_list.rb'))
      .to include('class UserListPage < Page', "'admin/user_list'", 'by_role(')
  end

  ['', 'my_pages'].each do |page_path|
    it "requires the page of a typed name#{" kept in #{page_path}" unless page_path.empty?}" do
      raider('utility', 'path', page_path) unless page_path.empty?
      generate('page', 'CheckoutPage')

      generate('spec', 'CheckoutPage')

      expect(required_files_missing('spec/checkout_page_spec.rb')).to be_empty
    end
  end

  it 'assumes selenium for a Gemfile that names no automation library' do
    File.write('Gemfile', "gem 'rake'\n")

    generate('page', 'cart')

    expect(File.read('page_objects/pages/cart.rb')).to include('by_role(')
  end

  it 'requires the page where it is when page_path does not have it' do
    generate('page', 'cart')
    raider('utility', 'path', 'my_pages')

    generate('spec', 'cart')

    expect(required_files_missing('spec/cart_page_spec.rb')).to be_empty
  end

  it 'knows a phone project whose Gemfile uses double quotes' do
    File.write('Gemfile', %(gem "appium_lib"\n))

    generate('page', 'cart')

    expect(File.read('page_objects/pages/cart.rb')).not_to include('by_role')
  end

  it 'reads a config that writes the browser as a symbol' do
    File.write('config/config.yml', "browser: :chrome\nurl: http://shop.test/\n")

    generate('page', 'cart')

    expect(File.read('page_objects/pages/cart.rb')).to include('class CartPage < Page', 'def url')
  end

  it 'nests modules for a name with folders' do
    generate('page', 'admin/users')
    generate('helper', 'admin/users')

    expect(File.read('page_objects/pages/admin/users.rb')).to include("module Admin\n  class UsersPage < Page")
    expect(File.read('helpers/admin/users_helper.rb')).to include("module Admin\n  module UsersHelper")
    expect(ruby_files_with_syntax_errors('.')).to be_empty
  end

  it 'uses the paths set in the config, and --path over them' do
    raider('utility', 'path', 'my_pages')
    raider('utility', 'path', 'my_specs', '--spec')
    raider('utility', 'path', 'my_helpers', '--helper')

    generate('scaffold', 'cart')
    generate('helper', 'cart')
    generate('page', 'user', '--path', 'elsewhere')

    expect(Dir['{my_pages,my_specs,my_helpers,elsewhere}/*'].sort)
      .to eq(%w[elsewhere/user_page.rb my_helpers/cart_helper.rb my_pages/cart_page.rb my_specs/cart_spec.rb])
    expect(File.read('my_specs/cart_spec.rb')).to include("require_relative '../my_pages/cart_page'")
  end

  it 'names the files the same way with --path, however the name was typed' do
    generate('page', 'CartPage', '--path', 'elsewhere')
    generate('spec', 'CartSpec', '--path', 'elsewhere')
    generate('helper', 'CartHelper', '--path', 'elsewhere')
    generate('component', 'MainMenu', '--path', 'elsewhere')

    expect(Dir.children('elsewhere').sort)
      .to eq(%w[cart_helper.rb cart_page.rb cart_spec.rb main_menu.rb])
  end

  it 'writes a spec and a page for each name, without warnings' do
    out = generate('scaffold', 'cart', 'user')

    expect(out).not_to include('Warning')
    %w[cart user].each do |name|
      expect(File).to exist("spec/#{name}_page_spec.rb")
      expect(File).to exist("page_objects/pages/#{name}.rb")
    end
  end

  it 'leaves out the address when the config has none' do
    File.delete('config/config.yml')

    out = generate('scaffold', 'cart')

    expect(out).to include('config/config.yml not found')
    expect(File.read('page_objects/pages/cart.rb')).not_to include('def url')
    expect(File.read('spec/cart_page_spec.rb')).not_to include('page.visit')
  end

  it 'warns outside a project' do
    FileUtils.mkdir(File.join(world, 'empty'))
    Dir.chdir(File.join(world, 'empty'))

    expect(generate('scaffold', 'cart')).to include('Gemfile not found', 'No Gemfile found')
    expect(File).to exist('spec/cart_page_spec.rb')
  end

  it 'stops on a config that is not YAML, and writes nothing' do
    File.write('config/config.yml', "url: [\n")

    expect { raider('generate', 'page', 'cart') }
      .to raise_error(ScaffoldProjectDetector::Error, /invalid YAML/)
    expect(File).not_to exist('page_objects/pages/cart.rb')
  end
end
