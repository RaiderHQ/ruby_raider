# frozen_string_literal: true

require 'socket'
require 'thor'
require_relative '../utilities/utilities'

class UtilityCommands < Thor
  def self.exit_on_failure? = true

  desc 'path [PATH]', 'Sets the default path for scaffolding'
  option :helper,
         type: :boolean, required: false, desc: 'The default path for your helpers', aliases: '-h'
  option :spec,
         type: :boolean, required: false, desc: 'The default path for your specs', aliases: '-s'

  def path(default_path)
    type = options.empty? ? 'page' : options.keys.first
    Utilities.send("#{type}_path=", default_path)
  end

  desc 'url [URL]', 'Sets the default url for a project'

  def url(default_url)
    Utilities.url = default_url
  end

  desc 'browser [BROWSER]', 'Sets the default browser for a project'
  option :opts,
         type: :array, required: false, desc: 'The options you want your browser to run with', aliases: '-o'
  option :delete,
         type: :boolean, required: false, desc: 'This will delete your browser options', aliases: '-d'

  def browser(default_browser = nil)
    Utilities.browser = default_browser if default_browser
    selected_options = options[:opts]
    browser_options(selected_options) if selected_options || options[:delete]
  end

  desc 'browser_options [OPTIONS]', 'Sets the browser arguments for the current browser (e.g. no-sandbox, headless)'
  option :delete,
         type: :boolean, required: false, desc: 'This will delete your browser options', aliases: '-d'

  def browser_options(*opts)
    Utilities.browser_options = opts unless opts.empty?
    Utilities.delete_browser_options if options[:delete]
  end

  desc 'headless [on/off]', 'Toggles headless mode for browser tests'

  def headless(toggle)
    enabled = on?(toggle)
    Utilities.headless = enabled
    state = enabled ? 'enabled' : 'disabled'
    say "Headless mode #{state}", :green
  end

  desc 'strict [on/off]', 'Toggles strict find_element (fails when a locator matches more than one element)'

  def strict(toggle)
    enabled = on?(toggle)
    Utilities.strict = enabled
    say "Strict mode #{enabled ? 'enabled' : 'disabled'}", :green
  end

  desc 'actionability [on/off]', 'Toggles the actionability wait before element actions'

  def actionability(toggle)
    enabled = on?(toggle)
    Utilities.actionability = enabled
    say "Actionability #{enabled ? 'enabled' : 'disabled'}", :green
  end

  desc 'raid', 'It runs all the tests in a project'
  option :parallel,
         type: :boolean, required: false, desc: 'It runs the tests in parallel', aliases: '-p'
  option :opts,
         type: :array, required: false, desc: 'The options that your run will run with', aliases: '-o'

  def raid
    selected_options = options[:opts]
    if options[:parallel]
      Utilities.parallel_run(selected_options)
    else
      Utilities.run(selected_options)
    end
  end

  desc 'timeout [SECONDS]', 'Sets the default test timeout in seconds'

  def timeout(seconds)
    Utilities.timeout = seconds
  end

  desc 'viewport [DIMENSIONS]', 'Sets the default viewport size (e.g. 1920x1080, 375x812)'

  def viewport(dimensions)
    Utilities.viewport = dimensions
  end

  desc 'platform [PLATFORM]', 'Sets the default platform for a cross-platform project'

  def platform(platform)
    Utilities.platform = platform
  end

  desc 'start_appium [--port PORT]', 'It starts the appium server on the saved port (4723 if none was saved)'
  long_desc <<~TEXT
    Starts the Appium server on this computer.

    --port PORT chooses the port (a whole number from 1 to 65535) and saves it as appium_port in
    config/config.yml, so the tests of the project connect to it without a change to the code.
    Without --port the saved port is used, or 4723 (Appium's default) if none was saved.
    Example: raider utility start_appium --port 4725
  TEXT
  option :port, type: :string, required: false, desc: 'The port for Appium, 1 to 65535', aliases: '-p'

  def start_appium
    port = valid_port(options[:port] || Utilities.appium_port)
    ensure_port_free(port)
    Utilities.appium_port = port if options[:port] && Dir.exist?('config')
    warn_tests_ignore_port(port)
    if port == Utilities::DEFAULT_APPIUM_PORT
      system 'appium'
    else
      system 'appium', '--port', port.to_s
    end
  end

  desc 'desktop', 'Downloads the Raider Desktop GUI application'
  option :path, type: :string, required: false,
                desc: 'Directory to save the download', aliases: '-p'

  def desktop
    require_relative '../utilities/desktop_downloader'
    version = DesktopDownloader.latest_version
    unless version
      say 'Could not reach GitHub releases. Check your internet connection.', :red
      return
    end

    say "Raider Desktop v#{version} available for #{DesktopDownloader.platform_display_name}"
    DesktopDownloader.download(options[:path])
    say 'Raider Desktop downloaded successfully!', :green
  end

  desc 'video [install|status|on|off]', 'Manages failure video recording (ffmpeg install, status, on/off)'

  def video(action)
    case action
    when 'install' then video_install
    when 'status' then video_status
    when 'on', 'off' then video_toggle(action == 'on')
    else
      say_error "Unknown video command '#{action}'. Use install|status|on|off", :red
      exit 1
    end
  end

  desc 'trace [on|off]', 'Turns trace capture on or off (writes trace.enabled in config/config.yml)'

  def trace(action)
    case action
    when 'on', 'off' then trace_toggle(action == 'on')
    else
      say_error "Unknown trace command '#{action}'. Use on|off", :red
      exit 1
    end
  end

  no_commands do
    def trace_toggle(enabled)
      Utilities.trace_enabled = enabled
      say "Trace capture #{enabled ? 'enabled' : 'disabled'}", :green
    end

    def video_install
      require_relative '../ruby_raider/ffmpeg'
      path = RubyRaider::Ffmpeg.ensure!
      exit 1 unless path

      say path
    end

    def video_status
      require_relative '../ruby_raider/ffmpeg'
      path = RubyRaider::Ffmpeg.resolve
      source = path && path == ENV['RAIDER_FFMPEG_PATH'] ? '(RAIDER_FFMPEG_PATH)' : RubyRaider::Ffmpeg::MANIFEST[:version]
      say "ffmpeg #{source}: #{path || 'not installed'}"
    end

    def video_toggle(enabled)
      Utilities.video_enabled = enabled
      say "Failure video #{enabled ? 'enabled' : 'disabled'}", :green
    end
  end

  private

  def valid_port(value)
    port = value.to_s.strip
    return port.to_i if port.match?(/\A\d{1,5}\z/) && port.to_i.between?(1, 65_535)

    say_error "'#{value}' is not a valid port. Use a whole number from 1 to 65535, " \
              'for example: raider utility start_appium --port 4725', :red
    exit 1
  end

  # A project made before the port was saved connects to 4723 whatever is saved.
  def warn_tests_ignore_port(port)
    helper = 'helpers/driver_helper.rb'
    return if port == Utilities::DEFAULT_APPIUM_PORT || !File.exist?(helper)

    content = File.read(helper)
    return unless content.include?('appium_lib') && !content.include?('appium_port')

    say_error "Warning: the tests of this project still connect to port 4723, not #{port}. Add to #{helper}:\n" \
              "  def appium_port\n    YAML.load_file('config/config.yml')['appium_port'] || 4723\n" \
              "  rescue Errno::ENOENT\n    4723\n  end\n" \
              "and pass 'appium_lib': { server_url: \"http://127.0.0.1:\#{appium_port}\" } in the " \
              'Appium::Driver.new call of configure_driver (not the BrowserStack one).', :yellow
  end

  # Appium listens on this computer, on IPv4 or IPv6.
  def port_in_use?(port)
    %w[127.0.0.1 ::1].any? do |host|
      Socket.tcp(host, port, connect_timeout: 1) { true }
    rescue SystemCallError, IOError
      false
    end
  end

  def ensure_port_free(port)
    return unless port_in_use?(port)

    say_error "Port #{port} is already in use. Choose another one with: raider utility start_appium --port <port> " \
              '(a whole number from 1 to 65535)', :red
    exit 1
  end

  def on?(toggle)
    %w[on true 1 yes].include?(toggle.downcase)
  end
end
