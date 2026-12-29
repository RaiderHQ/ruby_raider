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

  attr_reader :appium_device, :drags, :contexts, :rects

  def initialize(device)
    @appium_device = device
    @rects = Hash.new(Rect.new(0, 10, 400, 800))
    @drags = []
    @contexts = []
  end

  # The core driver, which takes the raw pointer actions.
  def driver = self

  # Keeps each drag as it goes to Appium.
  def perform_actions(fingers)
    @drags << fingers.map(&:encode)
  end

  # In a web page the driver measures the page, not the screen, so each context can have its own size in rects.
  def window_rect = @rects[@contexts.last]

  def window_rect=(rect)
    @rects.default = rect
  end

  def within_context(context)
    @contexts << context
    yield
  ensure
    @contexts << :back
  end

  def current_context = 'NATIVE_APP'

  # The points of each drag, without the actions around them.
  def points
    @drags.map { |fingers| fingers.first[:actions].filter_map { |action| action.values_at('x', 'y') if action['x'] } }
  end

  def execute_script(*); end

  def find_element(*); end

  def find_elements(*) = []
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
        expect(driver.points).to eq([points])
      end
    end

    it 'drags with one finger that slows down before it lifts' do
      page.scroll('down')
      move = { 'type' => 'pointerMove', 'origin' => :viewport }
      expect(driver.drags).to eq([[{ type: :pointer, id: 'finger', parameters: { pointerType: :touch }, actions: [
                                   move.merge('duration' => 0, 'x' => 200, 'y' => 650),
                                   { 'type' => 'pointerDown', 'button' => 0 },
                                   move.merge('duration' => 400, 'x' => 200, 'y' => 170),
                                   { type: :pause, duration: 100 },
                                   move.merge('duration' => 100, 'x' => 200, 'y' => 169),
                                   { 'type' => 'pointerUp', 'button' => 0 }
                                 ] }]])
    end

    it 'measures from the corner of the window' do
      driver.window_rect = GestureDriver::Rect.new(500, 10, 400, 800)
      page.scroll('down')
      expect(driver.points).to eq([[[700, 650], [700, 170], [700, 169]]])
    end

    it 'measures the screen, not the web page, and goes back to the page' do
      driver.window_rect = GestureDriver::Rect.new(0, 0, 980, 1700)
      driver.rects['NATIVE_APP'] = GestureDriver::Rect.new(0, 0, 400, 800)
      page.scroll('down')
      expect(driver.points).to eq([[[200, 640], [200, 160], [200, 159]]])
      expect(driver.contexts).to eq(['NATIVE_APP', :back])
    end

    context 'with the keyboard open' do
      before { allow(driver).to receive(:execute_script).with('mobile: isKeyboardShown').and_return(true) }

      it 'scrolls above the keyboard' do
        page.scroll('down')
        expect(driver.points).to eq([[[200, 330], [200, 130], [200, 129]]])
      end

      it 'swipes above it too, as a swipe that starts on the keys does nothing' do
        page.swipe('up')
        expect(driver.points).to eq([[[200, 330], [200, 130], [200, 129]]])
      end

      it 'scrolls sideways above it' do
        page.scroll('right')
        expect(driver.points).to eq([[[320, 230], [80, 230], [79, 230]]])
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

    it 'scrolls above a keyboard that does not close' do
      allow(driver).to receive(:execute_script).with('mobile: isKeyboardShown').and_return(true)
      allow(driver).to receive(:execute_script).with('mobile: hideKeyboard')
                                               .and_raise(Selenium::WebDriver::Error::UnknownError, 'cannot be hidden')
      expect(driver).to receive(:execute_script).with('mobile: scrollGesture', hash_including(top: 130, height: 200))
      page.scroll('down')
    end

    it 'tries only once to close a keyboard that does not close, as each try takes two seconds' do
      allow(driver).to receive(:find_element).and_raise(Selenium::WebDriver::Error::NoSuchElementError, 'gone')
      allow(driver).to receive(:execute_script).with('mobile: isKeyboardShown').and_return(true)
      expect(driver).to receive(:execute_script).with('mobile: hideKeyboard').once
                                                .and_raise(Selenium::WebDriver::Error::UnknownError, 'cannot be hidden')
      expect(driver).to receive(:execute_script).with('mobile: scrollGesture', hash_including(top: 130, height: 200)).exactly(3).times
      expect { page.scroll_to({ id: 'footer' }, max_scrolls: 3) }.to raise_error(Selenium::WebDriver::Error::NoSuchElementError)
    end

    it 'does not hide another error of the question about the keyboard' do
      allow(driver).to receive(:execute_script).with('mobile: isKeyboardShown')
                                               .and_raise(Selenium::WebDriver::Error::InvalidSessionIdError, 'session ended')
      expect { page.scroll('down') }.to raise_error(Selenium::WebDriver::Error::InvalidSessionIdError)
    end

    [Selenium::WebDriver::Error::UnknownCommandError, Selenium::WebDriver::Error::UnsupportedOperationError].each do |error|
      it "scrolls with a driver that answers the question about the keyboard with #{error.name[/\w+\z/]}" do
        allow(driver).to receive(:execute_script).with('mobile: isKeyboardShown').and_raise(error, 'unknown')
        expect(driver).to receive(:execute_script).with('mobile: scrollGesture', hash_including(top: 170, height: 480))
        page.scroll('down')
      end
    end

    it 'measures the screen, not the web page, and goes back to the page' do
      driver.window_rect = GestureDriver::Rect.new(0, 0, 300, 500)
      driver.rects['NATIVE_APP'] = GestureDriver::Rect.new(0, 0, 400, 800)
      expect_gesture('mobile: scrollGesture', { left: 80, top: 160, width: 240, height: 480, direction: 'down', percent: 1.0 })
      page.scroll('down')
      expect(driver.contexts).to eq(['NATIVE_APP', :back])
    end

    context 'with a list that covers a part of the screen' do
      def list(*sides)
        instance_double(Selenium::WebDriver::Element, rect: GestureDriver::Rect.new(*sides))
      end

      before { driver.window_rect = GestureDriver::Rect.new(0, 0, 800, 400) }

      it 'stays inside the largest list, as a drag on the header above it does nothing' do
        waits = []
        allow(driver).to receive(:find_elements).with({ uiautomator: 'new UiSelector().scrollable(true)' }) do
          waits << Raider::Wait.immediate?
          [list(0, 100, 800, 40), list(0, 100, 800, 200)]
        end
        expect_gesture('mobile: scrollGesture', { left: 160, top: 100, width: 480, height: 200, direction: 'up', percent: 1.0 })
        page.scroll('up')
        expect(waits).to eq([true])
      end

      it 'stays in the middle of the screen when the list is larger' do
        allow(driver).to receive(:find_elements).and_return([list(0, 20, 800, 380)])
        expect_gesture('mobile: swipeGesture', { left: 160, top: 80, width: 480, height: 240, direction: 'down', percent: 1.0 })
        page.swipe('down')
      end

      it 'takes the middle of the screen when the list is too small to drag in' do
        allow(driver).to receive(:find_elements).and_return([list(0, 341, 800, 59), list(785, 0, 15, 400)])
        expect_gesture('mobile: scrollGesture', { left: 160, top: 80, width: 480, height: 240, direction: 'down', percent: 1.0 })
        page.scroll('down')
      end

      it 'takes the middle of the screen when the list goes away while it is measured' do
        gone = instance_double(Selenium::WebDriver::Element)
        allow(gone).to receive(:rect).and_raise(Selenium::WebDriver::Error::StaleElementReferenceError, 'stale')
        allow(driver).to receive(:find_elements).and_return([gone])
        expect_gesture('mobile: scrollGesture', { left: 160, top: 80, width: 480, height: 240, direction: 'down', percent: 1.0 })
        page.scroll('down')
      end

      it 'takes the middle of the screen with a driver that refuses the uiautomator locator' do
        allow(driver).to receive(:find_elements).and_raise(Selenium::WebDriver::Error::InvalidSelectorError, 'not supported')
        expect_gesture('mobile: scrollGesture', { left: 160, top: 80, width: 480, height: 240, direction: 'down', percent: 1.0 })
        page.scroll('down')
      end

      # Each list has little or nothing in the middle of the screen: 216..864 by 468..1872.
      { 'at the top' => [[0, 150, 1080, 330], { left: 216, top: 234, width: 648, height: 246 }],
        'at the bottom' => [[0, 1850, 1080, 490], { left: 216, top: 1850, width: 648, height: 256 }],
        'at the left' => [[0, 0, 230, 2340], { left: 108, top: 468, width: 122, height: 1404 }],
        'at the right' => [[850, 0, 230, 2340], { left: 850, top: 468, width: 122, height: 1404 }] }.each do |place, (sides, area)|
        it "drags in a list #{place}, away from the system gestures" do
          driver.window_rect = GestureDriver::Rect.new(0, 0, 1080, 2340)
          allow(driver).to receive(:find_elements).and_return([list(*sides)])
          expect_gesture('mobile: scrollGesture', area.merge(direction: 'down', percent: 1.0))
          page.scroll('down')
        end
      end

      it 'keeps to the part in the middle when that is a quarter of it' do
        driver.window_rect = GestureDriver::Rect.new(0, 0, 1000, 1000)
        allow(driver).to receive(:find_elements).and_return([list(0, 650, 350, 350)])
        expect_gesture('mobile: scrollGesture', { left: 200, top: 650, width: 150, height: 150, direction: 'down', percent: 1.0 })
        page.scroll('down')
      end

      it 'takes the list with the most room, not the largest one' do
        driver.window_rect = GestureDriver::Rect.new(0, 0, 1080, 2340)
        allow(driver).to receive(:find_elements).and_return([list(0, 1850, 1080, 2000), list(0, 600, 1080, 900)])
        expect_gesture('mobile: scrollGesture', { left: 216, top: 600, width: 648, height: 900, direction: 'down', percent: 1.0 })
        page.scroll('down')
      end

      it 'stays above a keyboard that does not close' do
        driver.window_rect = GestureDriver::Rect.new(0, 0, 1080, 2340)
        allow(driver).to receive(:find_elements).and_return([list(0, 800, 1080, 1500)])
        allow(driver).to receive(:execute_script).with('mobile: isKeyboardShown').and_return(true)
        allow(driver).to receive(:execute_script).with('mobile: hideKeyboard')
                                                 .and_raise(Selenium::WebDriver::Error::UnknownError, 'cannot be hidden')
        expect(driver).to receive(:execute_script).with('mobile: scrollGesture', hash_including(top: 800, height: 136)).ordered
        page.scroll('down')
      end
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
      expect(driver).not_to receive(:execute_script).with('mobile: scrollGesture', anything)
      expect(page.scroll_to(locator)).to eq(element)
    end

    context 'with the Android keyboard open' do
      def field_at(top, visible: true)
        instance_double(Selenium::WebDriver::Element, displayed?: visible, rect: GestureDriver::Rect.new(0, top, 400, 20))
      end

      before do
        driver.window_rect = GestureDriver::Rect.new(0, 0, 400, 800)
        allow(driver).to receive(:execute_script).with('mobile: isKeyboardShown').and_return(true)
      end

      it 'leaves it open for an element plainly above it, as closing it also closes suggestions' do
        suggestion = field_at(300)
        allow(driver).to receive(:find_element).with(locator).and_return(suggestion)
        expect(driver).not_to receive(:execute_script).with('mobile: hideKeyboard')
        expect(page.scroll_to(locator)).to eq(suggestion)
      end

      it 'closes it and looks again for an element that can be behind it, as that counts as visible' do
        [field_at(301), field_at(100, visible: false)].each do |hidden|
          closed = false
          allow(driver).to receive(:execute_script).with('mobile: hideKeyboard') { closed = true }
          allow(driver).to receive(:find_element).with(locator) { closed ? element : hidden }
          expect(page.scroll_to(locator)).to eq(element)
        end
        expect(driver).not_to have_received(:execute_script).with('mobile: scrollGesture', anything)
      end

      it 'closes it and looks again before it scrolls when the element is not found' do
        closed = false
        allow(driver).to receive(:execute_script).with('mobile: hideKeyboard') { closed = true }
        allow(driver).to receive(:find_element).with(locator) do
          closed ? element : raise(Selenium::WebDriver::Error::NoSuchElementError, 'gone')
        end
        expect(driver).not_to receive(:execute_script).with('mobile: scrollGesture', anything)
        expect(page.scroll_to(locator)).to eq(element)
      end

      it 'closes it in landscape, where it can cover the whole app' do
        driver.window_rect = GestureDriver::Rect.new(0, 0, 800, 400)
        allow(driver).to receive(:find_element).with(locator).and_return(field_at(20))
        expect(driver).to receive(:execute_script).with('mobile: hideKeyboard')
        page.scroll_to(locator)
      end

      it 'closes it in a web page, where positions are those of the page' do
        allow(driver).to receive_messages(current_context: 'WEBVIEW_1', find_element: field_at(20))
        expect(driver).to receive(:execute_script).with('mobile: hideKeyboard')
        page.scroll_to(locator)
      end
    end

    context 'with the iOS keyboard open' do
      let(:driver) { GestureDriver.new(:ios) }
      # As measured on an iPhone: the keyboard's bounds leave out its top margin, so the bar ends a little above them.
      let(:parts) { { 'Keyboard' => [part(4, 540, 394, 243)], 'Toolbar' => [part(0, 465, 400, 48)] } }

      def part(*sides, holds: [])
        instance_double(Selenium::WebDriver::Element, rect: GestureDriver::Rect.new(*sides), find_elements: holds)
      end

      def row_at(top, visible: true)
        instance_double(Selenium::WebDriver::Element, displayed?: visible, rect: GestureDriver::Rect.new(0, top, 400, 20))
      end

      before do
        driver.window_rect = GestureDriver::Rect.new(0, 0, 400, 800)
        allow(driver).to receive(:execute_script).with('mobile: isKeyboardShown').and_return(true)
        allow(driver).to receive(:find_elements) { |by| parts.fetch(by.fetch(:class_name).delete_prefix('XCUIElementType'), []) }
        allow(driver).to receive(:find_element).with(locator).and_return(row_at(600))
      end

      it 'scrolls on to an element behind the keyboard or the bar above it' do
        above = row_at(454)
        allow(driver).to receive(:find_element).with(locator).and_return(row_at(600), row_at(455), above)
        expect(page.scroll_to(locator)).to eq(above)
        expect(driver.drags.size).to eq(2)
      end

      it 'says that the keyboard covers the element' do
        [row_at(600), row_at(600, visible: false)].each do |hidden|
          allow(driver).to receive(:find_element).with(locator).and_return(hidden)
          expect { page.scroll_to(locator, max_scrolls: 1) }
            .to raise_error(Selenium::WebDriver::Error::NoSuchElementError, /\Afound .*footer.*, but the keyboard covers it after 1 scrolls/)
        end
      end

      it 'does not blame the keyboard for an element below the screen' do
        allow(driver).to receive(:find_element).with(locator).and_return(row_at(900, visible: false))
        expect { page.scroll_to(locator, max_scrolls: 0) }.to raise_error(/but it was not visible/)
      end

      it 'returns a button of the bar above the keyboard, such as Done' do
        button = row_at(480)
        parts['Toolbar'] = [part(0, 465, 400, 48, holds: [button])]
        allow(driver).to receive(:find_element).with(locator).and_return(button)
        expect(page.scroll_to(locator)).to eq(button)
      end

      it 'scrolls on to a row behind the bar when the bar has another element for the locator' do
        above = row_at(300)
        parts['Toolbar'] = [part(0, 465, 400, 48, holds: [row_at(470)])]
        allow(driver).to receive(:find_element).with(locator).and_return(row_at(480), above)
        expect(page.scroll_to(locator)).to eq(above)
      end

      it 'returns a button between a toolbar of the app and the keyboard' do
        button = row_at(480)
        parts['Toolbar'] = [part(0, 400, 400, 48), part(0, 720, 400, 80)]
        allow(driver).to receive(:find_element).with(locator).and_return(button)
        expect(page.scroll_to(locator)).to eq(button)
      end

      it 'takes the short side of the keyboard in landscape, where iOS turns its bounds' do
        driver.window_rect = GestureDriver::Rect.new(0, 0, 800, 400)
        parts.replace('Keyboard' => [part(2, 75, 160, 720)])
        above = row_at(229)
        allow(driver).to receive(:find_element).with(locator).and_return(row_at(230), above)
        expect(page.scroll_to(locator)).to eq(above)
      end

      it 'finds the bar in the upper part of a low landscape screen' do
        driver.window_rect = GestureDriver::Rect.new(0, 0, 568, 320)
        parts.replace('Keyboard' => [part(2, 75, 158, 480)], 'Toolbar' => [part(0, 114, 568, 40)])
        above = row_at(103)
        allow(driver).to receive(:find_element).with(locator).and_return(row_at(104), above)
        expect(page.scroll_to(locator)).to eq(above)
      end

      it 'keeps to the part where it drags when it cannot find the keyboard' do
        parts.clear
        above = row_at(309)
        allow(driver).to receive(:find_element).with(locator).and_return(row_at(310), above)
        expect(page.scroll_to(locator)).to eq(above)
      end

      it 'does not try to close the keyboard, which iOS often cannot' do
        allow(driver).to receive(:find_element).with(locator).and_return(row_at(600), row_at(300))
        expect(driver).not_to receive(:execute_script).with('mobile: hideKeyboard')
        page.scroll_to(locator)
      end

      it 'leaves the elements of a web page alone, as a click on them does not tap the screen' do
        allow(driver).to receive(:current_context).and_return('WEBVIEW_1')
        page.scroll_to(locator)
        expect(driver.drags).to be_empty
      end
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
