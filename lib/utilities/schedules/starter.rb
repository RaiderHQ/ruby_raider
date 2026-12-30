# frozen_string_literal: true

require 'securerandom'
require_relative 'base'
require_relative 'kind'
require_relative 'run_log'

module RubyRaider
  module Schedules
    # .raider/schedules/start.rb, what an OS entry runs first: `ruby start.rb BUNDLE exec raider schedule run ...`.
    # It asks Bundler for the project's gems in a process of its own and hands over to bundle exec only when they
    # are all there. bundle exec itself installs missing gems when the project turns Bundler's auto_install on,
    # and no environment variable outranks the project's config. `raider schedule add` writes the script into the
    # project, whole, because the installed Raider may be one of the missing gems. Every schedule of the project
    # shares it, also those added earlier: keep the order of its arguments.
    module Starter
      PATH = "#{Kind::TESTS.dir}/start.rb".freeze
      # In the order they need each other
      PARTS = %w[base kind os/command_runner run_log notifier start_refusal].freeze
      # The check is the question Bundler's auto_install asks: it reads what is installed, so unlike `bundle check`
      # it never resolves online, clones or writes the lock. Bundler is found the way its own executable finds it,
      # so the check and the run load the same version. A missing gem has its own exit code: any Ruby error is 1.
      # The process that hands over loads nothing, as a library could clash with the project's version. Windows has
      # no exec that keeps the process Task Scheduler waits for, so bundle is loaded there.
      CHECK = <<~'RUBY'
        # frozen_string_literal: true

        # Written by raider schedule add: checks the project's gems, then starts the scheduled run
        if ARGV.first == '--check'
          bundle = ARGV.last
          abort "#{bundle} not found" unless File.file?(bundle)
          lib = File.expand_path('../lib', File.dirname(bundle))
          $LOAD_PATH.unshift(lib) if File.exist?(lib)
          require 'bundler'
          # The project's Bundler config can name another Gemfile, which bundle exec follows
          gemfile = Bundler.settings[:gemfile].to_s
          unless gemfile.empty?
            ENV['BUNDLE_GEMFILE'] = File.expand_path(gemfile)
            Bundler.reset_settings_and_root!
          end
          # Specs of a frozen project are looked up online when its lock is behind the Gemfile, so that ends here.
          # Only when frozen: Bundler 2.4 refuses other projects that are fine
          Bundler.definition.ensure_equivalent_gemfile_and_lockfile if Bundler.frozen_bundle?
          begin
            Bundler.definition.validate_runtime!
            Bundler.definition.specs
          # SolveFailure: no usable lock, and an installed gem needs one that isn't there
          rescue Bundler::GemNotFound, Bundler::GitError, Bundler::SolveFailure => e
            puts e.message
            exit 75
          end
          exit
        end

        check = IO.popen([RbConfig.ruby, __FILE__, '--check', ARGV.first], err: %i[child out], &:read)
        status = $?.exitstatus
        if status == 0
          ENV['BUNDLE_AUTO_INSTALL'] = 'false'
          exec(RbConfig.ruby, *ARGV) unless Gem.win_platform?
          $0 = ARGV.shift
          load($0)
          exit
        end
        puts check

      RUBY
      # A schedule's name and project are the 6th and 8th argument (Schedule#argv)
      REFUSE = "exit RubyRaider::Schedules::StartRefusal.new(ARGV[5], ARGV[7], status).call\n"

      def self.text
        parts = PARTS.map { |part| File.read(File.join(__dir__.to_s, "#{part}.rb"), encoding: Encoding::UTF_8).gsub(/^require_relative .*\n/, '') }
        [CHECK, *parts, REFUSE].join("\n")
      end

      # An entry can't run without it
      def self.installed?(root) = !File.size?(File.join(root, PATH)).nil?

      # Written whole through a temp file and a rename, never through a link; a schedule may be starting
      def self.install(project)
        RunLog.private_dir(project, Kind::TESTS.dir)
        file = project.path(PATH)
        temp = "#{file}.#{SecureRandom.hex(6)}.tmp"
        File.open(temp, File::WRONLY | File::CREAT | File::EXCL | RunLog::NOFOLLOW, 0o600) do |io|
          io.write(text)
          # An empty script would end every run without a word
          io.flush
          io.fsync
        end
        File.rename(temp, file)
      ensure
        FileUtils.rm_f(temp) if temp && File.exist?(temp)
      end
    end
  end
end
