# frozen_string_literal: true

require 'stringio'
require 'tmpdir'
require_relative 'fake_tools'
require_relative 'github_route'
require_relative '../../lib/ruby_raider'

# A folder of its own for each example, and `raider` run inside this process with what it printed
module CommandWorld
  def self.included(group)
    group.let(:world) { File.realpath(Dir.mktmpdir) }
    group.around do |example|
      saved = ENV.to_h.slice('PATH', 'HOME', 'RAIDER_TEST_GITHUB_PORT')
      before = Dir.pwd
      begin
        Dir.chdir(world)
        ENV['HOME'] = File.join(world, 'home')
        # Nothing listens on port 1
        ENV['RAIDER_TEST_GITHUB_PORT'] = '1'
        example.run
      ensure
        Dir.chdir(before)
        %w[PATH HOME RAIDER_TEST_GITHUB_PORT].each { |name| ENV[name] = saved[name] }
        FileUtils.rm_rf(world)
      end
    end
  end

  # Returns [exit code, everything printed]
  def raider(*args)
    original = [$stdout, $stderr]
    $stdout = $stderr = terminal
    RubyRaider::Raider.start(args.map(&:to_s))
    [0, $stdout.string]
  rescue SystemExit => e
    [e.status, $stdout.string]
  ensure
    $stdout, $stderr = original
  end

  # What the command prints. The menu also asks it for the size of the screen, which it can't tell
  def terminal
    StringIO.new.tap { |io| io.define_singleton_method(:ioctl) { |*| -1 } }
  end

  # Puts fake programs first on PATH and returns the file they note their calls in
  def fake_tools(*names, status: 0)
    bin = File.join(world, 'fake_bin')
    log = FakeTools.in(bin, *names, status:)
    ENV['PATH'] = FakeTools.path_with(bin)
    log
  end

  def config(project = '.') = YAML.load_file(File.join(project, 'config/config.yml'))

  def ruby_files_with_syntax_errors(folder)
    Dir["#{folder}/**/*.rb"].reject { |file| RubyVM::InstructionSequence.compile_file(file) }
  end
end
