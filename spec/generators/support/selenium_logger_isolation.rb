# frozen_string_literal: true

require 'selenium-webdriver'
require 'stringio'

# Loading a generated trace or network helper tells Selenium's process-wide logger
# to ignore :driver_bidi. Each example gets a fresh logger writing to
# selenium_log, and the previous logger comes back afterwards, so that ignore
# does not reach later specs.
module SeleniumLoggerIsolation
  def self.included(base)
    base.around do |example|
      previous = Selenium::WebDriver.instance_variable_get(:@logger)
      Selenium::WebDriver.instance_variable_set(:@logger, nil)
      Selenium::WebDriver.logger.output = selenium_log
      example.run
    ensure
      Selenium::WebDriver.instance_variable_set(:@logger, previous)
    end
  end

  def selenium_log
    @selenium_log ||= StringIO.new
  end

  # What a deprecation with this id writes to the example's Selenium log.
  def deprecation_output(old, id)
    selenium_log.truncate(0)
    selenium_log.rewind
    Selenium::WebDriver.logger.deprecate(old, id: id)
    selenium_log.string
  end
end
