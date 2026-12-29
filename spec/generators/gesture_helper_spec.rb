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

  attr_reader :appium_device, :drags
  attr_accessor :window_rect

  def initialize(device)
    @appium_device = device
    @window_rect = Rect.new(0, 10, 400, 800)
    @drags = []
  end

  # The core driver, which takes the raw pointer actions.
  def driver = self

  # Keeps the points of each drag, without the last one: the slow pixel that stops the content.
  def perform_actions(fingers)
    moves = fingers.first.encode[:actions].select { |action| action.key?('x') }
    @drags << moves.map { |move| move.values_at('x', 'y') }
  end

  def execute_script(*); end

  def find_element(*); end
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
      allow(driver).to receive(:execute_script).with('mobile: isKeyboardShown').and_return(false)
      expect(driver).to receive(:execute_script).with('mobile: swipe', { direction: 'left' })
      page.swipe('left')
    end

    # mobile: scroll focuses a field it starts on, and mobile: swipe flicks past content, so a scroll is a drag.
    { 'down' => [[200, 650], [200, 170], [200, 169]], 'up' => [[200, 170], [200, 650], [200, 651]],
      'left' => [[80, 410], [320, 410], [321, 410]], 'right' => [[320, 410], [80, 410], [79, 410]] }.each do |way, points|
      it "scrolls the screen #{way} with a drag the other way that ends slowly" do
        page.scroll(way)
        expect(driver.drags).to eq([points])
      end
    end

    context 'with the keyboard open' do
      before { allow(driver).to receive(:execute_script).with('mobile: isKeyboardShown').and_return(true) }

      it 'scrolls above the keyboard' do
        page.scroll('down')
        expect(driver.drags).to eq([[[200, 330], [200, 130], [200, 129]]])
      end

      it 'swipes above it too, as a swipe that starts on the keys does nothing' do
        page.swipe('up')
        expect(driver.drags).to eq([[[200, 330], [200, 130], [200, 129]]])
      end

      it 'scrolls sideways above it' do
        page.scroll('right')
        expect(driver.drags).to eq([[[320, 230], [80, 230], [79, 230]]])
      end
    end

    it 'scrolls an element by swiping it the other way' do
      expect(driver).to receive(:execute_script).with('mobile: swipe', { direction: 'up', element: 'el-1' })
      page.scroll(:down, element)
    end
  end

  context 'on Android' do
    let(:driver) { GestureDriver.new(:android) }

    def expect_gesture(command, arguments)
      allow(driver).to receive(:execute_script).with('mobile: isKeyboardShown').and_return(false)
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

    # In landscape the keyboard covers the whole app, and a drag on it types.
    it 'closes an open keyboard before it measures and scrolls' do
      allow(driver).to receive(:execute_script).with('mobile: isKeyboardShown').and_return(true)
      expect(driver).to receive(:execute_script).with('mobile: hideKeyboard').ordered
      expect(driver).to receive(:window_rect).ordered.and_call_original
      expect(driver).to receive(:execute_script).with('mobile: scrollGesture', hash_including(top: 170, height: 480)).ordered
      page.scroll('down')
    end

    it 'uses the middle of a landscape screen without a keyboard' do
      driver.window_rect = GestureDriver::Rect.new(0, 0, 800, 400)
      expect_gesture('mobile: scrollGesture', { left: 160, top: 80, width: 480, height: 240, direction: 'down', percent: 1.0 })
      page.scroll('down')
    end

    it 'measures from the corner of the window, which split screen moves' do
      driver.window_rect = GestureDriver::Rect.new(500, 10, 400, 800)
      expect_gesture('mobile: swipeGesture', { left: 580, top: 170, width: 240, height: 480, direction: 'left', percent: 1.0 })
      page.swipe('left')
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
      scrolls = 0
      element.visible = false
      allow(driver).to receive(:find_element).with(locator).and_return(element)
      expect(driver).to receive(:execute_script).with('mobile: scrollGesture', anything).twice do
        element.visible = (scrolls += 1) == 2
      end
      expect(page.scroll_to(locator)).to eq(element)
    end

    it 'fails when the element is found but never visible' do
      element.visible = false
      allow(driver).to receive(:find_element).with(locator).and_return(element)
      expect { page.scroll_to(locator, max_scrolls: 2) }
        .to raise_error(Selenium::WebDriver::Error::NoSuchElementError, /\Afound \{ accessibility_id: "footer" \}, but it was not visible after 2 scrolls/)
    end

    it 'looks again when the element went stale during a scroll' do
      stale = GestureDriver::Element.new('el-0')
      stale.define_singleton_method(:displayed?) { raise Selenium::WebDriver::Error::StaleElementReferenceError, 'stale' }
      allow(driver).to receive(:find_element).with(locator).and_return(stale, element)
      expect(page.scroll_to(locator)).to eq(element)
    end

    it 'gives up after 15 scrolls, about eight screens' do
      allow(driver).to receive(:find_element).and_raise(Selenium::WebDriver::Error::NoSuchElementError, 'gone')
      expect { page.scroll_to(locator) }.to raise_error(Selenium::WebDriver::Error::NoSuchElementError, /after 15 scrolls/)
    end

    it 'does not clash with an on_screen of the page' do
      page.define_singleton_method(:on_screen) { raise 'the page has its own' }
      allow(driver).to receive(:find_element).with(locator).and_return(element)
      expect(page.scroll_to(locator)).to eq(element)
    end

    it 'gives up after max_scrolls and names the locator' do
      allow(driver).to receive(:find_element).and_raise(Selenium::WebDriver::Error::NoSuchElementError, 'gone')
      expect(driver).to receive(:execute_script).with('mobile: scrollGesture', anything).exactly(3).times
      expect { page.scroll_to(locator, max_scrolls: 3) }
        .to raise_error(Selenium::WebDriver::Error::NoSuchElementError, /\Aunable to locate \{ accessibility_id: "footer" \} after 3 scrolls/)
    end
  end
end
