# frozen_string_literal: true

require 'erb'
require 'tmpdir'
require_relative '../../lib/generators/helper_generator'
require_relative '../../lib/ruby_raider/runtime'

# Stands in for the Appium driver: only the calls the gestures make.
class GestureDriver
  Rect = Struct.new(:x, :y, :width, :height)
  Element = Struct.new(:id, :visible) do
    def displayed? = visible
  end

  attr_reader :appium_device

  def initialize(device)
    @appium_device = device
  end

  def execute_script(*); end

  def find_element(*); end

  def window_rect
    Rect.new(0, 10, 400, 800)
  end
end

class GesturePage
  attr_reader :driver

  def initialize(driver)
    @driver = driver
  end

  def self.rendered
    generator = HelpersGenerator.new(%w[ios rspec proj])
    template = File.expand_path('../../lib/generators/templates/helpers/gesture_helper.tt', __dir__)
    ERB.new(File.read(template), trim_mode: '-').result(generator.instance_eval { binding })
  end
end

Dir.mktmpdir do |dir|
  path = File.join(dir, 'gesture_helper.rb')
  File.write(path, GesturePage.rendered)
  load path
end
GesturePage.include(GestureHelper)

describe 'gesture_helper template' do
  let(:element) { GestureDriver::Element.new('el-1', true) }
  let(:driver) { GestureDriver.new(:android) }
  let(:page) { GesturePage.new(driver) }

  context 'on iOS' do
    let(:driver) { GestureDriver.new(:ios) }

    it 'swipes the screen with mobile: swipe' do
      expect(driver).to receive(:execute_script).with('mobile: swipe', { direction: 'left' })
      page.swipe('left')
    end

    # mobile: scroll focuses a field it starts on instead of scrolling, so a scroll is a swipe the other way.
    { 'down' => 'up', 'up' => 'down', 'left' => 'right', 'right' => 'left' }.each do |scroll, swipe|
      it "scrolls the screen #{scroll} by swiping it #{swipe}" do
        expect(driver).to receive(:execute_script).with('mobile: swipe', { direction: swipe })
        page.scroll(scroll)
      end
    end

    it 'scrolls an element by swiping it the other way' do
      expect(driver).to receive(:execute_script).with('mobile: swipe', { direction: 'up', element: 'el-1' })
      page.scroll(:down, element)
    end
  end

  context 'on Android' do
    let(:driver) { GestureDriver.new(:android) }

    def expect_gesture(command, arguments, keyboard: false)
      allow(driver).to receive(:execute_script).with('mobile: isKeyboardShown').and_return(keyboard)
      expect(driver).to receive(:execute_script).with(command, arguments)
    end

    it 'swipes the middle of the screen, away from the system gestures at the edges' do
      expect_gesture('mobile: swipeGesture', { left: 80, top: 170, width: 240, height: 480, direction: 'up', percent: 1.0 })
      page.swipe('up')
    end

    it 'scrolls the middle of the screen too' do
      expect_gesture('mobile: scrollGesture', { left: 80, top: 170, width: 240, height: 480, direction: 'down', percent: 1.0 })
      page.scroll('down')
    end

    it 'stays above an open keyboard, where a drag would type' do
      expect_gesture('mobile: scrollGesture', { left: 80, top: 170, width: 240, height: 240, direction: 'down', percent: 1.0 },
                     keyboard: true)
      page.scroll('down')
    end

    it 'scrolls an element with mobile: scrollGesture and its element id' do
      expect(driver).to receive(:execute_script)
        .with('mobile: scrollGesture', { elementId: 'el-1', direction: 'down', percent: 0.75 })
      page.scroll('down', element)
    end
  end

  it 'rejects a direction other than up, down, left or right' do
    driver = GestureDriver.new(:ios)
    page = GesturePage.new(driver)
    expect { page.swipe('diagonal') }.to raise_error(ArgumentError, /direction must be up, down, left or right/)
  end

  describe '#scroll_to' do
    let(:locator) { { accessibility_id: 'footer' } }

    let(:driver) { GestureDriver.new(:android) }
    let(:scrolls) { [] }

    before { allow(driver).to receive(:execute_script).and_return(false) }

    it 'returns the element without scrolling when it is already there' do
      allow(driver).to receive(:find_element).with(locator).and_return(element)
      expect(driver).not_to receive(:execute_script)
      expect(page.scroll_to(locator)).to eq(element)
    end

    it 'scrolls between tries until the element appears' do
      attempts = 0
      immediate = []
      allow(driver).to receive(:find_element).with(locator) do
        immediate << Raider::Wait.immediate?
        attempts += 1
        raise Selenium::WebDriver::Error::NoSuchElementError, 'gone' if attempts < 3

        element
      end
      expect(driver).to receive(:execute_script).with('mobile: scrollGesture', anything).twice
      expect(page.scroll_to(locator, direction: 'up')).to eq(element)
      expect(immediate).to eq([true, true, true])
    end

    it 'scrolls on to an element that is found but not visible, as iOS finds those off the screen' do
      element.visible = false
      allow(driver).to receive(:find_element).with(locator).and_return(element)
      expect(driver).to receive(:execute_script).with('mobile: scrollGesture', anything).twice do
        scrolls << :scroll
        element.visible = scrolls.size == 2
      end
      expect(page.scroll_to(locator)).to eq(element)
    end

    it 'fails when the element is found but never visible' do
      element.visible = false
      allow(driver).to receive(:find_element).with(locator).and_return(element)
      expect { page.scroll_to(locator, max_scrolls: 2) }
        .to raise_error(Selenium::WebDriver::Error::NoSuchElementError, /footer.*on the screen after 2 scrolls/)
    end

    it 'looks again when the element went stale during a scroll' do
      stale = GestureDriver::Element.new('el-0')
      stale.define_singleton_method(:displayed?) { raise Selenium::WebDriver::Error::StaleElementReferenceError, 'stale' }
      allow(driver).to receive(:find_element).with(locator).and_return(stale, element)
      expect(page.scroll_to(locator)).to eq(element)
    end

    it 'gives up after max_scrolls and names the locator' do
      allow(driver).to receive(:find_element).and_raise(Selenium::WebDriver::Error::NoSuchElementError, 'gone')
      expect(driver).to receive(:execute_script).with('mobile: scrollGesture', anything).exactly(3).times
      expect { page.scroll_to(locator, max_scrolls: 3) }
        .to raise_error(Selenium::WebDriver::Error::NoSuchElementError, /accessibility_id.*footer.*on the screen after 3 scrolls/)
    end
  end
end
