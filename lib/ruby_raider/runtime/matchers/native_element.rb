# frozen_string_literal: true

require_relative '../context'

module Raider
  module Matchers
    # What a native Appium element holds, where the platforms differ from the web. Both platforms show the
    # placeholder of an empty field as its content; here such a field is empty.
    module NativeElement
      ANDROID_FIELD = /EditText|AutoCompleteTextView/

      class << self
        # :ios, :android or another platform name; nil in a browser or a webview.
        def platform(subject)
          return if Context.web_for?(subject)

          subject.instance_variable_get(:@bridge).capabilities[:platform_name].to_s.downcase.to_sym
        end

        # iOS sends the placeholder as the value and does not say so: text typed to equal it reads as empty too.
        def ios_value(element)
          value = element.attribute('value')
          value && value == element.attribute('placeholderValue') ? '' : value
        end

        # Android has no value attribute: a field's value is its text.
        def android_value(element)
          hint?(element) ? '' : element.text
        end

        # An Android button often has its words in the content description only. A field's description is its name.
        def android_description(element)
          element.attribute('class').to_s.match?(ANDROID_FIELD) ? '' : element.attribute('content-desc').to_s
        end

        private

        def hint?(element)
          element.attribute('showing-hint').to_s == 'true'
        rescue Selenium::WebDriver::Error::UnknownCommandError
          false # an older UiAutomator2 driver
        end
      end
    end
  end
end
