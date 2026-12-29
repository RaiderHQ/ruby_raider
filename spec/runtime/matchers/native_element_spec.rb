# frozen_string_literal: true

require 'rspec'
require_relative '../support/fake_bridge'
require_relative '../../../lib/ruby_raider/runtime/rspec'

# The answers of the fake bridge are what WebDriverAgent and UiAutomator2 returned for the same elements.
RSpec.describe 'Raider matchers on native elements' do
  include Raider::Matchers

  let(:context) { 'NATIVE_APP' }

  def element(platform, attributes)
    bridge = Raider::Spec::FakeBridge.new
    current = context
    bridge.define_singleton_method(:current_context) { current }
    bridge.define_singleton_method(:capabilities) { { platform_name: platform } }
    bridge.define_singleton_method(:element_text) { |_id| attributes.fetch('text') }
    bridge.define_singleton_method(:element_attribute) do |_element, name|
      attributes.fetch(name) { raise Selenium::WebDriver::Error::UnknownCommandError, "'#{name}' attribute is unknown" }
    end
    Selenium::WebDriver::Element.new(bridge, 'e1')
  end

  def passes?(matcher, element)
    matcher.matches?(element)
  end

  describe 'have_value on iOS' do
    let(:empty) { element('iOS', 'value' => 'Enter email', 'placeholderValue' => 'Enter email') }
    let(:filled) { element('iOS', 'value' => 'bob', 'placeholderValue' => 'Enter email') }

    it 'reads a field that shows its placeholder as empty' do
      expect(passes?(have_value('', wait: 0), empty)).to be(true)
      expect(passes?(have_value('Enter email', wait: 0), empty)).to be(false)
      expect(passes?(have_value(/./, wait: 0), empty)).to be(false)
    end

    it 'reads what was typed' do
      expect(passes?(have_value('bob', wait: 0), filled)).to be(true)
      expect(passes?(have_value('', wait: 0), filled)).to be(false)
    end

    it 'reads an element without a placeholder' do
      expect(passes?(have_value('1', wait: 0), element('iOS', 'value' => '1', 'placeholderValue' => nil))).to be(true)
      expect(passes?(have_value('', wait: 0), element('iOS', 'value' => nil, 'placeholderValue' => nil))).to be(true)
    end
  end

  describe 'have_value on Android' do
    it 'reads the text, as there is no value attribute' do
      field = element('Android', 'text' => 'bob', 'showing-hint' => 'false')
      expect(passes?(have_value('bob', wait: 0), field)).to be(true)
      expect(passes?(have_value('ann', wait: 0), field)).to be(false)
    end

    it 'reads a field that shows its hint as empty' do
      field = element('Android', 'text' => 'Enter email', 'showing-hint' => 'true')
      expect(passes?(have_value('', wait: 0), field)).to be(true)
      expect(passes?(have_value('Enter email', wait: 0), field)).to be(false)
    end

    it 'reads the text where the driver does not know showing-hint' do
      expect(passes?(have_value('bob', wait: 0), element('Android', 'text' => 'bob'))).to be(true)
    end
  end

  describe 'have_text on Android' do
    let(:button) { element('Android', 'text' => '', 'content-desc' => 'Add to Cart', 'class' => 'android.view.ViewGroup') }

    it 'reads the content description of an element without text' do
      expect(passes?(have_text('Add to Cart', wait: 0), button)).to be(true)
      expect(passes?(have_text('Remove', wait: 0), button)).to be(false)
      expect(have_text('Add to Cart', wait: 0).does_not_match?(button)).to be(false)
    end

    it 'keeps to the text when there is one' do
      label = element('Android', 'text' => 'Sold out', 'content-desc' => 'Add to Cart', 'class' => 'android.widget.Button')
      expect(passes?(have_text('Add to Cart', wait: 0), label)).to be(false)
    end

    it 'does not take the name of an empty field for its text' do
      field = element('Android', 'text' => '', 'content-desc' => 'Full Name', 'class' => 'android.widget.EditText')
      expect(passes?(have_text('Full Name', wait: 0), field)).to be(false)
    end
  end

  describe 'in a webview' do
    let(:context) { 'WEBVIEW_1' }

    it 'reads the value attribute and the text only' do
      field = element('Android', 'value' => 'bob', 'text' => '')
      expect(passes?(have_value('bob', wait: 0), field)).to be(true)
      expect(passes?(have_text('bob', wait: 0), field)).to be(false)
    end
  end
end
