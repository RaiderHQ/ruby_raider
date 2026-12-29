# frozen_string_literal: true

require_relative '../context'

module Raider
  module Matchers
    # What a native Appium element holds, where the platforms differ from the web. Both platforms show the
    # placeholder of an empty field as its content; here such a field is empty.
    module NativeElement
      # Views whose words are their text: an empty one shows nothing, whatever its description says.
      ANDROID_TEXT_VIEW = /EditText|AutoCompleteTextView|\Aandroid\.widget\.TextView\z/

      class << self
        # :ios, :android or another platform name; nil in a browser or a webview.
        def platform(subject)
          return if Context.web_for?(subject)

          subject.instance_variable_get(:@bridge).capabilities[:platform_name].to_s.downcase.to_sym
        end

        # iOS sends the placeholder as the value.
        def ios_value(element)
          without_placeholder(element, :ios, element.attribute('value'))
        end

        # Android has no value attribute: a field's value is its text.
        def android_value(element)
          without_placeholder(element, :android, element.text)
        end

        # The content, or '' when it is the placeholder of an empty field. iOS does not say that it is: text typed to
        # equal the placeholder reads as empty too.
        def without_placeholder(element, platform, content)
          return content if content.to_s.empty?

          shown = if platform == :ios
                    content == known_attribute(element, 'placeholderValue')
                  else
                    known_attribute(element, 'showing-hint').to_s == 'true'
                  end
          shown ? '' : content
        end

        # An Android button often has its words in the content description only.
        def android_description(element)
          element.attribute('class').to_s.match?(ANDROID_TEXT_VIEW) ? '' : element.attribute('content-desc').to_s
        end

        private

        # nil from a driver that does not know the attribute.
        def known_attribute(element, name)
          element.attribute(name)
        rescue Selenium::WebDriver::Error::UnknownCommandError
          nil
        end
      end
    end
  end
end
