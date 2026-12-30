# frozen_string_literal: true

require 'securerandom'
require_relative 'base'
require_relative 'kind'
require_relative 'run_log'

module RubyRaider
  module Schedules
    # .raider/schedules/start.rb, what an OS entry runs first: `ruby start.rb BUNDLE exec raider schedule run ...`.
    # It runs `bundle check`, which never installs, and hands over to bundle exec only when every gem is there.
    # bundle exec itself installs missing gems when the project turns Bundler's auto_install on, and no
    # environment variable outranks that. `raider schedule add` writes it into the project, whole, because
    # the installed Raider may be one of the missing gems.
    module Starter
      PATH = "#{Kind::TESTS.dir}/start.rb".freeze
      # In the order they need each other
      PARTS = %w[base kind os/command_runner run_log notifier start_refusal].freeze
      # Loads nothing before the check has passed: a library loaded here could clash with the project's version.
      # Windows has no exec that keeps the process Task Scheduler waits for, so bundle is loaded there.
      CHECK = <<~'RUBY'
        # frozen_string_literal: true

        # Written by raider schedule add: checks the project's gems, then starts the scheduled run
        check = IO.popen([RbConfig.ruby, ARGV.first, 'check'], err: %i[child out], &:read)
        status = $?.exitstatus
        if status == 0
          exec(RbConfig.ruby, *ARGV) unless Gem.win_platform?
          $0 = ARGV.shift
          load($0)
          exit
        end
        puts check

      RUBY
      REFUSE = "exit RubyRaider::Schedules::StartRefusal.new(ARGV[5], ARGV[7], status).call\n"

      def self.text
        parts = PARTS.map { |part| File.read(File.join(__dir__.to_s, "#{part}.rb"), encoding: Encoding::UTF_8).gsub(/^require_relative .*\n/, '') }
        [CHECK, *parts, REFUSE].join("\n")
      end

      # Written whole through a temp file and a rename, never through a link; a schedule may be starting
      def self.install(project)
        RunLog.private_dir(project, Kind::TESTS.dir)
        file = project.path(PATH)
        temp = "#{file}.#{SecureRandom.hex(6)}.tmp"
        File.open(temp, File::WRONLY | File::CREAT | File::EXCL | RunLog::NOFOLLOW, 0o600) { |io| io.write(text) }
        File.rename(temp, file)
      ensure
        FileUtils.rm_f(temp) if temp && File.exist?(temp)
      end
    end
  end
end
