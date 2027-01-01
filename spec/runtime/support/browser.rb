# frozen_string_literal: true

require 'selenium-webdriver'

module Raider
  module Spec
    # One headless Chrome per process, created after the runtime is required.
    module Browser
      FIXTURES_DIR = File.expand_path('../fixtures', __dir__)

      module_function

      def driver
        @driver ||= Selenium::WebDriver.for(:chrome, options: options)
      end

      def fixture_url(fixture)
        "file://#{File.expand_path(fixture, FIXTURES_DIR)}"
      end

      def open(fixture)
        driver.navigate.to(fixture_url(fixture))
      end

      # A browser that has just started holds a page's first CSS animation back for a while, so the element does
      # not move yet. Returns once it has moved twice, a tenth of a second apart, or raises after 10 seconds.
      def wait_until_moving(id)
        driver.execute_async_script(<<~JS, id)
          const [id, done] = arguments;
          const at = () => { const box = document.getElementById(id).getBoundingClientRect(); return `${Math.round(box.x)},${Math.round(box.y)}`; };
          let before = at();
          let moves = 0;
          const look = () => {
            const now = at();
            moves = now === before ? 0 : moves + 1;
            before = now;
            if (moves === 2) return done();
            setTimeout(look, 100);
          };
          setTimeout(look, 100);
        JS
      end

      def bidi_driver
        @bidi_driver ||= Selenium::WebDriver.for(:chrome, options: options.tap { |chrome| chrome.web_socket_url = true })
      end

      def quit_bidi
        @bidi_driver&.quit
        @bidi_driver = nil
      end

      def quit
        @driver&.quit
        @driver = nil
      end

      def options
        Selenium::WebDriver::Chrome::Options.new.tap do |chrome|
          %w[--headless=new --no-sandbox --disable-dev-shm-usage --window-size=1280,900].each do |flag|
            chrome.add_argument(flag)
          end
        end
      end
    end
  end
end
