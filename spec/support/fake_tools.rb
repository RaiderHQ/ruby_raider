# frozen_string_literal: true

require 'fileutils'
require 'rbconfig'

# Programs that would install from the internet or start a server, replaced by ones that only note how they were called
module FakeTools
  # Makes a folder of fake programs. Each appends "name args (in folder)" to log, and exits with `status`
  def self.in(folder, *names, status: 0)
    FileUtils.mkdir_p(folder)
    log = File.join(folder, 'calls.log')
    names.each do |name|
      file = File.join(folder, name)
      File.write(file, "#!/bin/sh\necho \"#{name} $* (in $(basename \"$PWD\"))\" >> '#{log}'\nexit #{status}\n")
      File.chmod(0o755, file)
    end
    log
  end

  def self.path_with(folder) = "#{folder}#{File::PATH_SEPARATOR}#{ENV.fetch('PATH')}"
end
