# frozen_string_literal: true

require 'json'
require 'securerandom'
require 'time'
require 'yaml'
require_relative 'base'
require_relative 'kind'
require_relative 'notifier'
require_relative 'run_log'

module RubyRaider
  module Schedules
    # Records a scheduled run whose check of the project's gems failed (Starter), as RunWrapper records one that could not start: a
    # setup_error line in runs.jsonl, one line of output and, with notify on, a notification. It runs from the
    # copy in start.rb (Starter), where Raider and the project's gems may be missing: only Ruby's own libraries.
    # :reek:TooManyInstanceVariables { max_instance_variables: 5 } -- the run, and the injected stream and notifier
    class StartRefusal
      # The project as RunLog reads it
      Folder = Struct.new(:root) do
        def path(relative) = File.join(root, relative)
      end
      EXIT = 2
      # What the check in start.rb exits with when gems are missing
      MISSING = 75

      def initialize(name, root, check_status, out: $stdout, notifier: Notifier.new)
        @name = name
        @folder = Folder.new(root)
        @missing = check_status == MISSING
        @out = out
        @notifier = notifier
      end

      # The exit code. Nothing is recorded for a schedule that schedules.yml doesn't have, as in RunWrapper.
      def call
        entry = saved_entry
        record if entry
        text = reason
        @out.puts("Schedule #{@name} could not start: #{text}")
        @notifier.notify("Ruby Raider: #{@name} failed", "Could not start: #{text}") if entry && entry['notify'] == true
        EXIT
      end

      private

      # Windows tasks keep no scheduler.log
      def reason
        return 'some gems are not installed. Run bundle install in the project.' if @missing

        details = Gem.win_platform? ? 'the run output' : "#{Kind::TESTS.dir}/#{@name}/scheduler.log"
        "the project's gems could not be checked, see #{details}"
      end

      def saved_entry
        data = YAML.safe_load(File.read(@folder.path("#{Kind::TESTS.dir}/schedules.yml"), encoding: Encoding::UTF_8))
        data['schedules'].find { |entry| entry['name'] == @name }
      rescue SystemCallError, Psych::Exception, NoMethodError, TypeError
        nil
      end

      def record
        now = Time.now.getutc.iso8601(3)
        line = { 'run_id' => SecureRandom.hex(8), 'started_at' => now, 'finished_at' => now, 'status' => 'setup_error',
                 'counts' => { 'total' => 0, 'passed' => 0, 'failed' => 0, 'skipped' => 0 }, 'trigger' => 'schedule',
                 'results_dir' => 'raider-results' }
        line['reason'] = 'gems_missing' if @missing
        RunLog.new(@folder, @name).append(line)
      rescue Error, SystemCallError => e
        @out.puts("Could not record the run: #{Schedules.printable(e.message)}")
      end
    end
  end
end
