# frozen_string_literal: true

require 'selenium-webdriver'
require_relative 'errors'
require_relative 'locator_converter'

module Raider
  FINDERS = {
    label: 'raider label',
    placeholder: 'raider placeholder',
    alt: 'raider alt',
    title: 'raider title',
    text: 'raider text',
    test_id: 'raider test id',
    role: 'raider role'
  }.freeze

  # Registers the Raider locator keys and converter on Selenium and Appium.
  module Finders
    BRIDGE = 'Selenium::WebDriver::Remote::Bridge'
    SEARCH_CONTEXT = 'Selenium::WebDriver::SearchContext'
    # selenium-webdriver 4.55 dropped the BiDiBridge subclass: a BiDi session is a
    # Remote::Bridge extended with BiDi modules, so it copies Bridge's converter.
    # Up to 4.54 BiDiBridge keeps a converter of its own and needs its own wrap.
    SELENIUM_BRIDGES = %w[Selenium::WebDriver::Remote::Bridge Selenium::WebDriver::Remote::BiDiBridge].freeze
    APPIUM_BRIDGES = %w[Appium::Core::Base::Bridge Appium::Core::Base::BiDiBridge].freeze

    module_function

    def register
      context = Selenium::WebDriver::SearchContext
      context.extra_finders = (context.extra_finders || {}).merge(FINDERS)
    end

    # Covers a late `require 'appium_lib'`, which overwrites the finder table
    # and assigns its own bridge converter. Bridges created before the wrap keep
    # the converter they copied; require the runtime before creating a driver.
    def ensure_registered
      register unless Selenium::WebDriver::SearchContext.finders.key?(:label)
      install_appium_converters
    end

    def install_converter(bridge_class)
      return if bridge_class.locator_converter.is_a?(LocatorConverter)

      bridge_class.locator_converter = LocatorConverter.new(bridge_class.locator_converter)
    end

    def install
      register
      install_converters(SELENIUM_BRIDGES)
      install_appium_converters
    end

    # Each bridge class keeps its own converter, so the BiDi subclasses need
    # their own wrap. Appium classes are only touched when Appium is loaded.
    def install_appium_converters
      install_converters(APPIUM_BRIDGES)
    end

    # Wraps each named bridge class this Selenium or Appium version defines.
    def install_converters(names)
      names.each { |name| install_converter(Object.const_get(name)) if Object.const_defined?(name) }
    end

    def check_api
      bridge = Selenium::WebDriver::Remote::Bridge
      context = Selenium::WebDriver::SearchContext
      raise Error, "#{BRIDGE} must respond to locator_converter=" unless bridge.respond_to?(:locator_converter=)
      raise Error, "#{SEARCH_CONTEXT} must respond to extra_finders=" unless context.respond_to?(:extra_finders=)
    end

    def guard
      return unless ObjectSpace.each_object(Selenium::WebDriver::Remote::Bridge).any?

      raise Error, "require 'ruby_raider/runtime' before creating the driver"
    end
  end
end
