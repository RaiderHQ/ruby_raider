# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'
require_relative '../../lib/commands/scaffolding_commands'

RSpec.describe 'Scaffolded require_relative paths' do
  let(:scaffold) { ScaffoldingCommands }
  let(:config) { "browser: chrome\nurl: http://localhost:3000\n" }

  let(:project_name) { 'project' }
  let(:sandbox) { File.realpath(Dir.mktmpdir) }
  let(:project) { File.join(sandbox, project_name) }

  around do |example|
    FileUtils.mkdir_p(%w[page_objects/pages page_objects/abstract page_objects/components spec config]
                        .map { |sub| File.join(project, sub) })
    File.write(File.join(project, 'Gemfile'), "gem 'selenium-webdriver'\n")
    File.write(File.join(project, 'config/config.yml'), config)
    File.write(File.join(project, 'page_objects/abstract/page.rb'), "class Page; end\n")
    File.write(File.join(project, 'page_objects/abstract/component.rb'), "class Component; end\n")
    Dir.chdir(project) { example.run }
  ensure
    FileUtils.rm_rf(sandbox)
  end

  def generate(type, name, path = nil)
    args = [name]
    args << "--path=#{path}" if path
    scaffold.new.invoke(type, nil, args)
  end

  def require_line(file)
    File.read(file).lines[2].chomp
  end

  # Loads the file in a fresh Ruby process and reports the class it defines,
  # so a require_relative that does not resolve fails the example.
  def load_and_report(file, constant)
    script = "load #{File.expand_path(file).inspect}; print #{constant}.superclass"
    out, err, status = Open3.capture3(RbConfig.ruby, '-e', script)
    expect(status.success?).to be(true), "#{file} failed to load:\n#{err}"
    out
  end

  def valid_ruby?(file)
    RubyVM::InstructionSequence.compile(File.read(file))
    true
  rescue SyntaxError
    false
  end

  describe 'page objects' do
    it 'keeps the default location output unchanged' do
      generate(:page, 'login')
      expect(File.read('page_objects/pages/login.rb')).to eq(<<~RUBY)
        # frozen_string_literal: true

        require_relative '../abstract/page'
        class LoginPage < Page
          def url(_page)
            'login'
          end

          # Actions

          private

          # Elements
          # Example: def submit_button = driver.find_element(by_role('button', name: 'Submit'))
        end
      RUBY
      expect(load_and_report('page_objects/pages/login.rb', 'LoginPage')).to eq('Page')
    end

    it 'climbs out of a deeper folder under pages' do
      generate(:page, 'users', 'page_objects/pages/admin/settings')
      file = 'page_objects/pages/admin/settings/users_page.rb'
      expect(require_line(file)).to eq("require_relative '../../../abstract/page'")
      expect(load_and_report(file, 'UsersPage')).to eq('Page')
    end

    it 'resolves for a nested page name' do
      generate(:page, 'admin/users')
      file = 'page_objects/pages/admin/users.rb'
      expect(require_line(file)).to eq("require_relative '../../abstract/page'")
      expect(load_and_report(file, 'Admin::UsersPage')).to eq('Page')
    end

    it 'resolves for a --path outside page_objects' do
      generate(:page, 'lol', 'models')
      file = 'models/lol_page.rb'
      expect(require_line(file)).to eq("require_relative '../page_objects/abstract/page'")
      expect(load_and_report(file, 'LolPage')).to eq('Page')
    end

    it 'resolves for an absolute --path inside the project' do
      generate(:page, 'lol', File.join(project, 'models/deep'))
      file = 'models/deep/lol_page.rb'
      expect(require_line(file)).to eq("require_relative '../../page_objects/abstract/page'")
      expect(load_and_report(file, 'LolPage')).to eq('Page')
    end

    it 'resolves an absolute --path given through a symlink to the project' do
      link = File.join(Dir.mktmpdir, 'link')
      File.symlink(project, link)
      generate(:page, 'lol', File.join(link, 'models/deep'))
      file = 'models/deep/lol_page.rb'
      expect(require_line(file)).to eq("require_relative '../../page_objects/abstract/page'")
      expect(load_and_report(file, 'LolPage')).to eq('Page')
    ensure
      FileUtils.rm_rf(File.dirname(link))
    end

    it 'resolves for a --path outside the project' do
      outside = File.join(sandbox, 'shared/pages')
      generate(:page, 'lol', outside)
      file = File.join(outside, 'lol_page.rb')
      expect(require_line(file)).to eq("require_relative '../../project/page_objects/abstract/page'")
      expect(load_and_report(file, 'LolPage')).to eq('Page')
    end

    context "when the project folder's name has a quote" do
      let(:project_name) { "o'brien" }

      it 'keeps the conventional line for a --path outside the project' do
        outside = File.join(sandbox, 'shared')
        generate(:page, 'lol', outside)
        file = File.join(outside, 'lol_page.rb')
        expect(require_line(file)).to eq("require_relative '../abstract/page'")
        expect(valid_ruby?(file)).to be(true)
      end

      it 'still computes paths inside the project' do
        generate(:page, 'lol', 'models')
        expect(require_line('models/lol_page.rb')).to eq("require_relative '../page_objects/abstract/page'")
        expect(load_and_report('models/lol_page.rb', 'LolPage')).to eq('Page')
      end
    end

    it 'keeps the conventional line when the project has no abstract page' do
      FileUtils.rm_f('page_objects/abstract/page.rb')
      generate(:page, 'lol', 'models')
      expect(require_line('models/lol_page.rb')).to eq("require_relative '../abstract/page'")
    end
  end

  describe 'components' do
    it 'keeps the default location output unchanged' do
      generate(:component, 'sidebar')
      expect(require_line('page_objects/components/sidebar.rb')).to eq("require_relative '../abstract/component'")
      expect(load_and_report('page_objects/components/sidebar.rb', 'Sidebar')).to eq('Component')
    end

    it 'resolves from a deeper folder' do
      generate(:component, 'sidebar', 'page_objects/components/nav')
      file = 'page_objects/components/nav/sidebar.rb'
      expect(require_line(file)).to eq("require_relative '../../abstract/component'")
      expect(load_and_report(file, 'Sidebar')).to eq('Component')
    end
  end

  describe 'specs' do
    # Runs the spec's require in a fresh Ruby process (describe stubbed out) and
    # reports the page class it loaded.
    def load_spec_and_report(spec_file, constant)
      script = "def describe(*) = nil; load #{File.expand_path(spec_file).inspect}; print #{constant}.superclass"
      out, err, status = Open3.capture3(RbConfig.ruby, '-e', script)
      expect(status.success?).to be(true), "#{spec_file} failed to load:\n#{err}"
      out
    end

    def page_file_for(spec_file)
      target = File.read(spec_file)[/require_relative '([^']+)'/, 1]
      File.expand_path("#{target}.rb", File.dirname(spec_file))
    end

    it 'keeps the default location output unchanged and points at the default page' do
      generate(:spec, 'login')
      generate(:page, 'login')
      expect(require_line('spec/login_page_spec.rb')).to eq("require_relative '../page_objects/pages/login'")
      expect(page_file_for('spec/login_page_spec.rb')).to eq(File.join(project, 'page_objects/pages/login.rb'))
      expect(load_spec_and_report('spec/login_page_spec.rb', 'LoginPage')).to eq('Page')
    end

    it 'points at the default page from a deeper spec folder' do
      generate(:spec, 'login', 'spec/ui/auth')
      generate(:page, 'login')
      expect(require_line('spec/ui/auth/login_spec.rb')).to eq("require_relative '../../../page_objects/pages/login'")
      expect(load_spec_and_report('spec/ui/auth/login_spec.rb', 'LoginPage')).to eq('Page')
    end

    it 'points at the default page for a nested name' do
      generate(:spec, 'admin/users')
      generate(:page, 'admin/users')
      expect(page_file_for('spec/admin/users_page_spec.rb'))
        .to eq(File.join(project, 'page_objects/pages/admin/users.rb'))
    end

    context 'when config sets page_path' do
      let(:config) { "url: http://localhost:3000\npage_path: page_objects/screens\n" }

      it 'points at the page where raider g page writes it' do
        scaffold.new.invoke(:scaffold, nil, %w[checkout])
        expect(page_file_for('spec/checkout_page_spec.rb'))
          .to eq(File.join(project, 'page_objects/screens/checkout_page.rb'))
        expect(load_spec_and_report('spec/checkout_page_spec.rb', 'CheckoutPage')).to eq('Page')
      end

      it 'points at a page that already sits at the default location' do
        generate(:page, 'login', 'page_objects/pages')
        FileUtils.mv('page_objects/pages/login_page.rb', 'page_objects/pages/login.rb')
        generate(:spec, 'login')
        expect(require_line('spec/login_page_spec.rb')).to eq("require_relative '../page_objects/pages/login'")
        expect(load_spec_and_report('spec/login_page_spec.rb', 'LoginPage')).to eq('Page')
      end
    end

    context 'when page_path has a quote' do
      let(:config) { "url: http://localhost:3000\npage_path: \"page_objects/o'screens\"\n" }

      it 'keeps the conventional line' do
        generate(:spec, 'login')
        expect(require_line('spec/login_page_spec.rb')).to eq("require_relative '../page_objects/pages/login'")
        expect(valid_ruby?('spec/login_page_spec.rb')).to be(true)
      end
    end
  end
end
