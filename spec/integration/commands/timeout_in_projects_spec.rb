# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'rbconfig'
require 'yaml'
require_relative '../../../lib/generators/invoke_generators'
require_relative '../../../lib/commands/utility_commands'

describe 'raider utility timeout in generated projects' do
  root = File.expand_path('../../..', __dir__)

  # Looks for an element that never shows up, the way a test of the project would: a new process that
  # reads config/config.yml. Prints the timeout, how long the lookup took and how often it looked.
  probe = <<~RUBY
    require 'ruby_raider/runtime'
    require #{File.join(root, 'spec/runtime/support/fake_bridge').inspect}
    bridge = Raider::Spec::FakeBridge.new
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    Raider::Spec.driver(bridge).find_elements(id: 'never-there')
    puts Raider.timeout, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, bridge.calls.size
  RUBY

  define_method(:look_for_nothing) do
    env = { 'RAIDER_TIMEOUT' => nil }
    output, status = Open3.capture2e(env, RbConfig.ruby, '-I', File.join(root, 'lib'), '-e', probe)
    raise output unless status.success?

    timeout, seconds, looks = output.split("\n").last(3)
    { timeout: timeout.to_f, seconds: seconds.to_f, looks: looks.to_i }
  end

  { 'Selenium' => 'selenium', 'Appium' => 'ios' }.each do |name, automation|
    context "with a #{name} project" do
      project = "timeout_#{automation}_project"

      before(:all) do # rubocop:disable RSpec/BeforeAfterAll
        InvokeGenerators.generate_framework(automation: automation, framework: 'rspec', name: project)
      end

      after(:all) { FileUtils.rm_rf(project) } # rubocop:disable RSpec/BeforeAfterAll

      around { |example| Dir.chdir(project) { example.run } }

      def set_timeout(value)
        UtilityCommands.start(['timeout', value])
      end

      it 'keeps 20 seconds' do
        set_timeout('20')
        expect(YAML.load_file('config/config.yml')['timeout']).to eql(20)
      end

      it 'looks once without waiting after 0' do
        set_timeout('0')
        result = look_for_nothing
        expect(result.values_at(:timeout, :looks)).to eq([0, 1])
        expect(result[:seconds]).to be < 0.5
      end

      it 'waits up to 2.5 seconds after 2.5' do
        set_timeout('2.5')
        result = look_for_nothing
        expect(result[:timeout]).to eq(2.5)
        expect(result[:seconds]).to be_between(2.5, 4)
      end
    end
  end
end
