# frozen_string_literal: true

require 'selenium-webdriver'
require_relative 'observer'
require_relative 'actionability'
require_relative 'native_tap'

module Raider
  # Waits for actionability before each Element action. force: true skips the
  # checks except that the element must still be attached.
  module Actionable
    def click(force: false)
      Observer.emit_action(self, :click) do |run|
        started = Observer.clock
        raider_gate(run, :click, force)
        begin
          super()
        rescue Selenium::WebDriver::Error::StaleElementReferenceError => e
          raise if force || !NativeTap.missed?(self)

          NativeTap.again(self, e, started) { super() }
        end
      rescue Selenium::WebDriver::Error::ElementClickInterceptedError
        raise if force || !Actionability.slotted_content?(self)

        bridge.action.click(self).perform
      end
    end

    def send_keys(*keys, force: false)
      Observer.emit_action(self, :send_keys, keys) do |run|
        raider_gate(run, :send_keys, force)
        super(*keys)
      end
    end
    alias send_key send_keys

    def clear(force: false)
      Observer.emit_action(self, :clear) do |run|
        raider_gate(run, :clear, force)
        super()
      end
    end

    def submit(force: false)
      Observer.emit_action(self, :submit) do |run|
        raider_gate(run, :submit, force)
        super()
      end
    end

    private

    def raider_gate(run, action, force)
      retries = Actionability.ensure(self, action, force: force)
      run&.ready(retries)
    end
  end
end

Selenium::WebDriver::Element.prepend(Raider::Actionable)
