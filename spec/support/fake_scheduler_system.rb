# frozen_string_literal: true

# Loaded into a `raider` process (ruby -r this_file bin/raider ...). Every command Ruby Raider gives the
# operating system goes to the program fake_system_program.rb instead, run by Raider's own CommandRunner:
# the real launchctl, schtasks, systemctl, crontab and notification tools are never started.
# $FAKE_HOST_OS picks the system Raider believes it is on; the tests it starts keep the real one.
require 'rbconfig'

# ARGV names the command in raider, in start.rb and in `bundle exec raider`, and not in `bundle exec rspec`
RbConfig::CONFIG['host_os'] = ENV['FAKE_HOST_OS'] if ENV['FAKE_HOST_OS'] && ARGV.intersect?(%w[schedule flow])

module FakeSchedulerSystem
  PROGRAM = File.expand_path('fake_system_program.rb', __dir__)

  def call(*argv, **)
    super(RbConfig.ruby, PROGRAM, *argv, **)
  end
end

# Declared empty here and filled by Raider's own file later: the prepended call goes before the real one
module RubyRaider
  module Schedules
    module Os
      class CommandRunner
        prepend FakeSchedulerSystem
      end
    end
  end
end
