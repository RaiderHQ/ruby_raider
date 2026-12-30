# frozen_string_literal: true

require 'json'
require 'open3'
require 'tmpdir'
require_relative '../spec_helper'

module FailureAttachmentsSpec
  LIB = File.expand_path('../../../lib', __dir__)

  # Stand-ins for the gems and helpers around the generated spec_helper.rb. The fake driver writes a real file, as
  # Selenium and Appium do, so a path that cannot be written raises the same error.
  STUBS = {
    'stubs/rspec/retry.rb' => <<~RUBY,
      RSpec.configure do |config|
        config.add_setting :verbose_retry
        config.add_setting :display_try_failure_messages
        config.add_setting :default_retry_count
      end
    RUBY
    'stubs/raider_reporter/rspec.rb' => <<~RUBY,
      require 'json'
      module RaiderReporter
        def self.attach(name, path, **)
          File.write('attached.jsonl', JSON.generate(name: name, size: File.size(path)) + "\\n", mode: 'a')
        end
        module RSpec
          class Formatter
            ::RSpec::Core::Formatters.register self
            def initialize(_output); end
          end
        end
      end
    RUBY
    'helpers/driver_helper.rb' => <<~RUBY,
      require_relative 'trace_helper'

      def Dir.mktmpdir(*) = raise(Errno::ENOSPC) if ENV['FULL_DISK']

      class FakeDriver
        def save_screenshot(path)
          raise 'the browser is gone' if ENV['BROKEN_SCREENSHOT']

          File.binwrite(path, 'png')
        end
        alias screenshot save_screenshot

        def manage = self
        def window = self
        def maximize; end
        def resize_to(*); end
        def start_driver; end
        def quit; end
        def quit_driver; end
      end

      module DriverHelper
        def driver = @driver ||= FakeDriver.new
        def remember_tested_app; end

        # From the given question on
        def other_app_open? = (@asked = @asked.to_i + 1) >= ENV.fetch('OTHER_APP', 9).to_i
      end
    RUBY
    'helpers/video_helper.rb' => <<~RUBY,
      module VideoHelper
        class Recorder
          def start; end
          def cleanup; end
          def stop(keep:) = keep ? 'video.stub'.tap { |path| File.write(path, 'video') } : nil
        end

        def self.recorder_for(_driver) = Recorder.new
        def self.final_attempt?(_example) = true
      end
    RUBY
    'helpers/trace_helper.rb' => <<~RUBY,
      module TraceHelper
        class Recorder
          def start; end
          def cleanup; end
          def stop(keep:, test:) = keep ? 'trace.stub'.tap { |path| File.write(path, test[:full_name]) } : nil
        end

        def self.recorder_for(_driver) = Recorder.new
        def self.keep_all? = false
      end
    RUBY
    'helpers/network_helper.rb' => "module NetworkHelper\n  def self.finish(_driver); end\nend\n",
    'helpers/screenshot_helper.rb' => "module ScreenshotHelper\n  def self.reset; end\nend\n"
  }.freeze
end

describe 'What a failing test attaches in a generated project' do
  def run_failing_test(automation, test_name, env = {})
    project = ensure_project(framework: 'rspec', automation:, examples: false)
    Dir.mktmpdir do |dir|
      FileUtils.cp_r("#{project}/.", dir)
      FailureAttachmentsSpec::STUBS.each do |path, content|
        FileUtils.mkdir_p(File.dirname(File.join(dir, path)))
        File.write(File.join(dir, path), content)
      end
      File.write(File.join(dir, 'failing_spec.rb'), <<~RUBY)
        require_relative 'helpers/spec_helper'
        RSpec.describe('Page') { it(#{test_name.dump}) { raise 'original failure' } }
      RUBY
      output, = Open3.capture2e(env, 'rspec', '--options', File::NULL, '--format', 'progress', '-I', 'stubs',
                                '-I', FailureAttachmentsSpec::LIB, 'failing_spec.rb', chdir: dir)
      log = File.join(dir, 'attached.jsonl')
      { output:, attached: File.exist?(log) ? File.readlines(log).map { |line| JSON.parse(line)['name'] } : [] }
    end
  end

  AUTOMATION_TYPES.each do |automation|
    context "with #{automation}" do
      # Only Selenium projects record a trace.
      recordings = automation == 'selenium' ? %w[video trace] : %w[video]

      { 'a slash' => 'shows a/b results', 'more than 255 bytes' => 'long name ' * 30 }.each do |label, test_name|
        it "keeps the screenshot and #{recordings.join(' and ')} when the test name has #{label}" do
          result = run_failing_test(automation, test_name)

          expect(result[:attached]).to eq(['screenshot', *recordings]), result[:output]
          expect(result[:output]).to include('original failure', '1 example, 1 failure')
        end
      end

      { 'the screenshot cannot be taken' => ['BROKEN_SCREENSHOT', 'RuntimeError: the browser is gone'],
        'the disk is full' => ['FULL_DISK', 'Errno::ENOSPC: No space left on device'] }.each do |label, (variable, reason)|
        it "keeps #{recordings.join(' and ')} and says why when #{label}" do
          result = run_failing_test(automation, 'opens', variable => '1')

          expect(result[:attached]).to eq(recordings), result[:output]
          expect(result[:output]).to include('original failure', "[screenshot] not saved: #{reason}")
        end
      end
    end
  end

  %w[ios cross_platform].product(%w[1 2]).each do |automation, question|
    it "keeps no picture of another app in #{automation}, and says so, when it is there at look #{question}" do
      result = run_failing_test(automation, 'opens', 'OTHER_APP' => question)

      expect(result[:attached]).to eq(['Another app was open', 'video']), result[:output]
      expect(result[:output]).to include('original failure')
    end
  end
end
