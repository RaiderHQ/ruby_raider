# frozen_string_literal: true

require 'selenium-webdriver'
require_relative 'config'
require_relative 'errors'
require_relative 'wait'
require_relative 'context'
require_relative 'observer'
require_relative 'actionability'

module Raider
  # Repeats a tap on an iPhone app that certainly did not happen. For a click, WebDriverAgent looks the element up and
  # only then taps, so a stale element means no tap. Typing and clearing look again after the first key, and other
  # drivers may do so after a tap: those are never repeated, since that could buy something twice.
  module NativeTap
    STALE = Selenium::WebDriver::Error::StaleElementReferenceError

    class << self
      # Whether a stale element on click proves that nothing was tapped, and the element can be found again.
      def missed?(element)
        Raider.actionability && !Observer.origin_of(element).nil? && iphone?(element) && !Context.web_for?(element)
      end

      # Waits for the same element to be back and ready, then yields to tap it; started is when the click began.
      def again(element, error, started)
        Wait.until(timeout: [Raider.timeout - (Observer.clock - started), 0].max) do
          next false unless back?(element)

          Actionability.ensure(element, :click, force: false)
          yield
          true
        rescue STALE
          false
        end
      rescue TimeoutError
        raise Actionability.gone(element, Observer.clock - started), cause: error
      end

      private

      # WebDriverAgent forgets a stale element until it is found again. Its id comes from the element itself, so the
      # same id is the same element, never another one that matches the locator.
      def back?(element)
        parent, args = Observer.origin_of(element)
        Wait.immediately { parent.find_elements(*args) }.include?(element)
      end

      def iphone?(element)
        capabilities = element.instance_variable_get(:@bridge)&.capabilities
        return false unless capabilities

        # A new session stores platformName as :platform_name; an attached one keeps the name.
        platform = capabilities[:platform_name] || capabilities['platformName']
        automation = capabilities['automationName'] || capabilities['appium:automationName']
        [platform, automation].map { |name| name.to_s.downcase } == %w[ios xcuitest]
      end
    end
  end
end
