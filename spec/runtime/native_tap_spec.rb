# frozen_string_literal: true

require 'rspec'
require_relative '../../lib/ruby_raider/runtime'
require_relative 'support/fake_bridge'

# WebDriverAgent reports a stale element on click before it taps, and forgets the element.
RSpec.describe 'Raider::NativeTap' do
  let(:context) { 'NATIVE_APP' }
  let(:bridge) do
    name = context
    Class.new(Raider::Spec::FakeBridge) { define_method(:current_context) { name } }.new
  end
  let(:capabilities) { session('platformName' => 'iOS', 'automationName' => 'XCUITest') }
  let(:element) do
    bridge.enqueue(['ok'])
    driver.find_element(id: 'OK')
  end

  before do
    Raider.reset
    Raider.timeout = 0.4
    Raider::Actionability.reset_notice
    allow($stderr).to receive(:puts)
    bridge.capabilities = capabilities
    bridge.answer(:element_displayed?, true).answer(:element_enabled?, true)
    element
  end

  after { Raider.reset }

  # The capabilities of a new session, built from the driver's answer as Selenium and Appium's client do.
  def session(answer) = answer && Selenium::WebDriver::Remote::Capabilities.json_create(answer)
  def stale_class = Selenium::WebDriver::Error::StaleElementReferenceError
  def stale = stale_class.new('kAXErrorServerNotFound')
  def driver = @driver ||= Raider::Spec.driver(bridge)
  def commands(name) = bridge.calls.count { |call| call.first == name }

  it 'finds the same element again and taps it' do
    bridge.fail_first(:click_element, stale)
    bridge.enqueue(%w[other ok])
    element.click
    expect(bridge.calls.last(3).map(&:first)).to eq(%i[click_element find_elements_by click_element])
    expect(bridge.calls.last).to eq([:click_element, 'ok'])
  end

  {
    'a prefixed automation name' => lambda {
      Selenium::WebDriver::Remote::Capabilities.json_create('platformName' => 'iOS', 'appium:automationName' => 'XCUITest')
    },
    # Appium's attach_to keeps the names as they are
    'an attached session' => lambda {
      Selenium::WebDriver::Remote::Capabilities.new.tap { |own| own.merge!('platformName' => 'iOS', 'automationName' => 'XCUITest') }
    }
  }.each do |name, build|
    it "taps again with #{name}" do
      bridge.capabilities = build.call
      bridge.fail_first(:click_element, stale)
      bridge.enqueue(['ok'])
      element.click
      expect(commands(:click_element)).to eq(2)
    end
  end

  it 'keeps looking until the app answers again' do
    bridge.fail_first(:click_element, stale, stale)
    [[], ['ok'], ['ok']].each { |ids| bridge.enqueue(ids) }
    element.click
    expect(commands(:click_element)).to eq(3)
  end

  it 'taps an element of find_elements again' do
    bridge.enqueue(%w[first second])
    second = driver.find_elements(id: 'OK').last
    bridge.fail_first(:click_element, stale)
    bridge.enqueue(%w[first second])
    second.click
    expect(bridge.calls.last).to eq([:click_element, 'second'])
  end

  it 'never taps another element that matches the locator' do
    bridge.fail_first(:click_element, stale)
    10.times { bridge.enqueue(['other']) }
    expect { element.click }.to raise_error(stale_class, /waited 0\.[45]\d?s for `id "OK"`/)
    expect(commands(:click_element)).to eq(1)
  end

  it 'counts the wait before the tap in the timeout' do
    bridge.fail_first(:click_element, stale)
    allow(element).to receive(:displayed?) { sleep(0.3) || true }
    started = Raider::Observer.clock
    expect { element.click }.to raise_error(stale_class)
    expect(Raider::Observer.clock - started).to be < 0.6
  end

  it 'does not repeat a tap that failed in another way' do
    bridge.fail_first(:click_element, Selenium::WebDriver::Error::UnknownError.new('no answer'))
    expect { element.click }.to raise_error(Selenium::WebDriver::Error::UnknownError)
    expect(commands(:click_element)).to eq(1)
  end

  it 'does not repeat typing or clearing, which can go stale after the first key' do
    bridge.fail_first(:send_keys_to_element, stale)
    bridge.fail_first(:clear_element, stale)
    2.times { bridge.enqueue(['ok']) }
    expect { element.send_keys('a') }.to raise_error(stale_class)
    expect { element.clear }.to raise_error(stale_class)
    expect([commands(:send_keys_to_element), commands(:clear_element)]).to eq([1, 1])
  end

  it 'does not repeat a forced tap, or any with actionability off' do
    bridge.fail_first(:click_element, stale, stale)
    2.times { bridge.enqueue(['ok']) }
    expect { element.click(force: true) }.to raise_error(stale_class)
    Raider.actionability = false
    expect { element.click }.to raise_error(stale_class)
    expect(commands(:click_element)).to eq(2)
  end

  it 'does not repeat the tap of an element it cannot find again' do
    bridge.fail_first(:click_element, stale)
    expect { Selenium::WebDriver::Element.new(bridge, 'ok').click }.to raise_error(stale_class)
    expect(commands(:click_element)).to eq(1)
  end

  [
    { 'platformName' => 'Android', 'automationName' => 'UiAutomator2' },
    { 'platformName' => 'tvOS', 'automationName' => 'XCUITest' },
    nil
  ].each do |other|
    context "with the capabilities #{other.inspect}" do
      let(:capabilities) { session(other) }

      it 'does not repeat the tap, which may have happened' do
        bridge.fail_first(:click_element, stale)
        bridge.enqueue(['ok'])
        expect { element.click }.to raise_error(stale_class)
        expect(commands(:click_element)).to eq(1)
      end
    end
  end

  context 'with a webview of an iPhone app' do
    let(:context) { 'WEBVIEW_1' }

    it 'does not repeat the click' do
      bridge.fail_first(:click_element, stale)
      bridge.enqueue(['ok'])
      expect { element.click }.to raise_error(stale_class)
      expect(commands(:click_element)).to eq(1)
    end
  end
end
