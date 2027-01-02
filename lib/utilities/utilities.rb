# frozen_string_literal: true

require 'yaml'

module Utilities
  @path = 'config/config.yml'

  class << self
    def browser=(browser)
      reload_config
      name = browser.to_s.delete_prefix(':')
      @config['browser'] = name
      @config['browser_arguments'] ||= {}
      @config['browser_arguments'][name] ||= []
      overwrite_yaml
    end

    def page_path=(path)
      set('page_path', path)
    end

    def spec_path=(path)
      set('spec_path', path)
    end

    def helper_path=(path)
      set('helper_path', path)
    end

    def url=(url)
      set('url', url)
    end

    def timeout=(seconds)
      set('timeout', parse_timeout(seconds.to_s))
    end

    def viewport=(dimensions)
      width, height = dimensions.split('x').map(&:to_i)
      set('viewport', { 'width' => width, 'height' => height })
    end

    def platform=(platform)
      set('platform', platform)
    end

    def browser_options=(opts)
      reload_config
      browser_name = @config['browser'] || 'chrome'
      @config['browser_arguments'] ||= {}
      @config['browser_arguments'][browser_name] = Array(opts).flatten
      overwrite_yaml
    end

    def delete_browser_options
      reload_config
      browser_name = @config['browser'] || 'chrome'
      @config['browser_arguments'] ||= {}
      @config['browser_arguments'][browser_name] = []
      overwrite_yaml
    end

    def headless=(enabled)
      set('headless', enabled)
    end

    def strict=(enabled)
      set('strict', enabled)
    end

    def actionability=(enabled)
      set('actionability', enabled)
    end

    def video_enabled=(enabled)
      reload_config
      video = @config['video']
      @config['video'] = (video.is_a?(Hash) ? video : {}).merge('enabled' => enabled)
      overwrite_yaml
    end

    def trace_enabled=(enabled)
      reload_config
      trace = @config['trace']
      @config['trace'] = (trace.is_a?(Hash) ? trace : {}).merge('enabled' => enabled)
      overwrite_yaml
    end

    # Set multiple config keys in a single YAML write.
    # Usage: Utilities.batch_update(browser: 'chrome', timeout: 30)
    def batch_update(**settings)
      reload_config
      settings.each { |key, value| @config[key.to_s] = value }
      overwrite_yaml
    end

    def run(opts = nil)
      system "rspec spec/ #{opts}"
    end

    def parallel_run(opts = nil, _settings = nil)
      system "parallel_rspec spec/ #{opts}"
    end

    private

    # Whole or decimal seconds, 0 or more. Refuses anything else before the config is touched.
    def parse_timeout(text)
      return Integer(text, 10) if text.match?(/\A\d+\z/)

      seconds = Float(text) if text.match?(/\A\d*\.\d+\z/)
      return seconds if seconds&.finite?

      raise ArgumentError, "Invalid timeout #{text.inspect}. Use a number of seconds, 0 or more, for example 10 or 2.5"
    end

    # Single-key setter: reloads from disk, updates, and writes back
    def set(key, value)
      reload_config
      @config[key] = value
      overwrite_yaml
    end

    def overwrite_yaml
      File.open(@path, 'w') { |file| YAML.dump(@config, file) }
    end

    # Always reload from disk so external changes (e.g. desktop app) are picked up
    def reload_config
      @config = File.exist?(@path) ? YAML.load_file(@path) : {}
    end

    def config
      @config || reload_config
    end
  end
end
