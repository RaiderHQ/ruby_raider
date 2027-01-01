# frozen_string_literal: true

require 'rspec'
require 'ruby_raider/ffmpeg'
require_relative '../../lib/ruby_raider/runtime'
require_relative '../../lib/ruby_raider/runtime/rspec'
require_relative 'support/fake_bridge'

# Wording and fallbacks a user meets when something goes wrong.
RSpec.describe 'Raider when something goes wrong' do
  include Raider::Matchers

  let(:bridge) { Raider::Spec::FakeBridge.new }
  let(:element) do
    bridge.enqueue(['e'])
    Raider::Spec.driver(bridge).find_element(id: 'e')
  end
  let(:intercepted) { Selenium::WebDriver::Error::ElementClickInterceptedError.new('intercepted') }

  before do
    Raider.reset
    Raider.timeout = 0.2
    allow($stderr).to receive(:puts)
  end

  after { Raider.reset }

  it 'words a failed value, attribute and disabled check' do
    bridge.answer(:element_attribute, 'Ann').answer(:element_enabled?, true)
    {
      have_value('Bob') => 'to have value "Bob", last seen "Ann"',
      have_attribute('name', 'Bob') => 'to have attribute "name" "Bob", last seen "Ann"',
      be_disabled => 'to be disabled, last seen enabled'
    }.each do |matcher, message|
      expect { expect(element).to matcher }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError, /\Aexpected <element> #{Regexp.escape(message)} after /)
    end
  end

  context 'when a click is intercepted' do
    before do
      allow(bridge).to receive(:click_element).and_raise(intercepted)
      bridge.script_results.push(nil) # ready to click
    end

    it 'clicks with the pointer when a shadow slot is all that is in the way' do
      pointer = instance_double(Selenium::WebDriver::ActionBuilder, perform: nil)
      builder = instance_double(Selenium::WebDriver::ActionBuilder, click: pointer)
      allow(bridge).to receive(:action).and_return(builder)
      bridge.script_results.push(true, nil) # in a shadow root, nothing covers it

      element.click

      expect(builder).to have_received(:click).with(element)
      expect(pointer).to have_received(:perform)
    end

    it 'keeps the refusal when something really covers the element' do
      bridge.script_results.push(true, { 'check' => 'events' })
      expect { element.click }.to raise_error(intercepted)
    end

    it 'keeps the refusal outside a shadow root' do
      bridge.script_results.push(false)
      expect { element.click }.to raise_error(intercepted)
    end
  end

  it 'warns and installs nothing when the ffmpeg address is not an address' do
    warnings = []
    manifest = { version: '9.9', assets: { 'linux-x64' => { url: 'https://bad host', sha256: '0' * 64 } } }
    result = RubyRaider::Ffmpeg.ensure!(env: { 'RAIDER_CACHE_DIR' => '/nonexistent-raider' }, manifest:,
                                        platform: 'linux-x64', warn: ->(message) { warnings << message })
    expect(result).to be_nil
    expect(warnings).to eq(['refusing non-https ffmpeg url: https://bad host'])
  end
end
