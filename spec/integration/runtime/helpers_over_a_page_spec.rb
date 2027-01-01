# frozen_string_literal: true

# rubocop:disable RSpec/MultipleExpectations
require 'open3'
require 'rbconfig'
require 'rspec'
require 'tmpdir'
require_relative '../../../lib/ruby_raider/runtime'
require_relative '../../../lib/ruby_raider/runtime/rspec'
require_relative '../../runtime/support/stand_in_page'

# The runtime's parts together, as a project's test uses them. Only the browser is a stand-in.
describe 'Browser helpers working together' do
  include Raider::Matchers
  include Raider::Helpers

  let(:page) { Raider::Spec::StandInPage.new }
  let(:driver) { page.driver }
  let(:failure) { RSpec::Expectations::ExpectationNotMetError }

  around do |example|
    quiet = ENV.fetch('RAIDER_QUIET', nil)
    ENV['RAIDER_QUIET'] = '1'
    Raider.reset
    Raider.timeout = 0.3
    example.run
  ensure
    ENV['RAIDER_QUIET'] = quiet
    Raider.reset
  end

  # Changes its answer after it was asked twice, as a page does a moment later.
  def later(before, after)
    asked = 0
    -> { (asked += 1) > 2 ? after : before }
  end

  def says(text) = /\A#{Regexp.escape(text)} after \d+(\.\d+)?s\z/

  describe 'finding' do
    it 'turns label, text, placeholder, alt, title and test id into real locators' do
      Raider.test_id_attribute = 'data-qa'
      [{ label: 'Email' }, { text: "Ann's \"cart\"" }, { placeholder: 'Search' }, { alt: 'Logo' },
       { title: ['Help', { exact: true }] }, { test_id: 'pay' }].each_with_index do |locator, index|
        page.add("n#{index}", locator)
        expect(driver.find_element(locator).ref.last).to eq("n#{index}")
      end
      sent = page.calls.map { |call| call[2] }
      expect(sent).to include('[placeholder*="Search"]', '[alt*="Logo"]', '[title="Help"]', '[data-qa="pay"]')
      expect(sent.grep(/label/).first).to include("//label[contains(normalize-space(.), 'Email')]")
      expect(sent.grep(/concat/).first).to include(%q(concat('Ann', "'", 's "cart"')))
    end

    it 'refuses a locator it cannot use, saying why' do
      expect { driver.find_element(label: ' ') }.to raise_error(ArgumentError, 'label: needs a non-empty value')
      expect { driver.find_element(test_id: %w[a b]) }
        .to raise_error(ArgumentError, 'test_id: expected a value or [value, { exact: }]')
      Raider.test_id_attribute = 'a b'
      expect { driver.find_element(test_id: 'x') }.to raise_error(ArgumentError, 'invalid attribute name: a b')
    end

    it 'waits for an element, and says how long when it never comes' do
      node = page.add('late', { id: 'late' }, gone: later(true, false))
      expect(driver.find_element(id: 'late').ref.last).to eq(node.id)
      expect { driver.find_element(id: 'never') }.to raise_error(
        Selenium::WebDriver::Error::NoSuchElementError, /\Ano such element: \{ id: "never" \} \(waited \d+(?:\.\d+)?s\)/
      )
      expect(driver.find_elements(css: '.never')).to eq([])
    end

    it 'names every match when a locator finds too many' do
      4.times { |n| page.add("r#{n}", { css: '.row' }, tag: 'li', text: "Item #{n}", attributes: { 'class' => 'row odd big' }) }
      expect { driver.find_element(css: '.row') }.to raise_error(
        Raider::AmbiguousMatch,
        '`{ css: ".row" }` matched 4 elements: `<li class="row odd">Item 0</li>`, `<li class="row odd">Item 1</li>`, ' \
        '`<li class="row odd">Item 2</li>` (+1 more); use find_elements, or narrow the locator'
      )
      Raider.strict = false
      expect(driver.find_element(css: '.row').ref.last).to eq('r0')
    end

    it 'refuses a locator that matches exactly two elements' do
      2.times { |n| page.add("t#{n}", { css: '.twin' }) }
      expect { driver.find_element(css: '.twin') }.to raise_error(Raider::AmbiguousMatch, /matched 2 elements/)
    end

    it 'never lets a find wait past the time limit of the wait around it' do
      Raider.timeout = 5
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      expect { Raider::Wait.until(timeout: 0.2) { driver.find_element(id: 'never') } }
        .to raise_error(Selenium::WebDriver::Error::NoSuchElementError)
      expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 2
    end

    it 'finds by role, installing the role engine in the page once' do
      page.add('save', tag: 'button', role: 'button', name: 'Save')
      page.add('home', tag: 'a', role: 'link', name: 'Home')
      expect(driver.find_element(by_role('button', name: 'Save')).ref.last).to eq('save')
      expect(driver.find_elements(by_role(%i[button link])).map { |found| found.ref.last }).to eq(%w[save home])
      expect(page.script_calls.count { |script, *| script.start_with?(Raider::RoleFinder::ENGINE) }).to eq(1)
      expect { driver.find_element(by_role(:dialog, has_text: 'Pay', has: by_role('button'), nth: 0)) }.to raise_error(
        Selenium::WebDriver::Error::NoSuchElementError,
        /by_role\('dialog', has_text: "Pay", has: by_role\('button'\), nth: 0\)/
      )
      expect(page.script_calls.last.last).to include('hasText' => 'Pay', 'nth' => 0, 'has' => hash_including('role' => 'button'))
    end

    {
      'a role that does not exist' => [['buton'], "unknown role 'buton'; roles are the ARIA role names such as button, link, textbox"],
      'no role at all' => [[[]], 'role: the list of roles is empty'],
      'a name that is not text' => [['button', { name: 1 }], 'role: name must be a String, got Integer'],
      'a level on a button' => [['button', { level: 2 }], "level: only applies to the heading role, not 'button'"],
      'a level out of range' => [['heading', { level: 7 }], 'level: must be an Integer from 1 to 6, got 7'],
      'empty text' => [['button', { has_text: ' ' }], 'has_text: must be a non-empty String, got " "'],
      'a has: that is not a locator' => [['list', { has: { xpath: 'a' } }], 'has: must be by_role(...) or { css: \'...\' }, got {xpath: "a"}'],
      'an nth that is not a number' => [['button', { nth: 'last' }], 'nth: must be an Integer (0 is the first, -1 the last), got "last"']
    }.each do |mistake, ((role, options), message)|
      it "explains #{mistake}" do
        expect { by_role(role, **(options || {})) }.to raise_error(ArgumentError, message)
      end
    end
  end

  describe 'checks' do
    let(:status) do
      page.add('status', { id: 'status' }, tag: 'p', text: later('Sending', "Order \n received"),
                                           attributes: { 'id' => 'status', 'value' => 'Ann', 'data-state' => 'done' })
      driver.find_element(id: 'status')
    end

    it 'wait until the page shows what is expected' do
      expect(status).to have_text('Order received')
      expect(status).to have_text(/received\z/, exact: true)
      expect(status).to have_value('Ann').and have_value(/nn/)
      expect(status).to have_attribute('data-state').and have_attribute('data-state', /do/)
      expect(status).to be_visible.and be_enabled
      expect(status).not_to be_checked
      expect(driver).to have_title('Shop').and have_url(%r{/basket\z})
      expect(driver).to have_css('#status').and have_element(id: 'status')
      expect(driver).not_to have_xpath('//table')
    end

    it 'fail on a pattern that does not match' do
      [have_text(/Refunded/), have_value(/Bob/), have_attribute('data-state', /open/)].each do |matcher|
        expect { expect(status).to matcher }.to raise_error(failure)
      end
      [have_title(/Till/), have_url(/refunded/)].each do |matcher|
        expect { expect(driver).to matcher }.to raise_error(failure)
      end
    end

    it 'say what was expected and what was last seen when they fail' do
      {
        have_value('Bob') => 'to have value "Bob", last seen "Ann"',
        have_attribute('data-state', 'open') => 'to have attribute "data-state" "open", last seen "done"',
        have_attribute('data-role') => 'to have attribute "data-role", last seen nil',
        be_hidden => 'to be hidden, last seen visible',
        be_disabled => 'to be disabled, last seen enabled',
        be_checked => 'to be checked, last seen unchecked'
      }.each do |matcher, message|
        expect { expect(status).to matcher }
          .to raise_error(failure, %r{\Aexpected <p id="status">.*</p> #{Regexp.escape(message)} after [\d.]+s\z}m)
      end
      expect { expect(driver).to have_title('Till') }
        .to raise_error(failure, says('expected the page to have title "Till", last seen "Shop"'))
      expect { expect(driver).not_to have_css('#status') }
        .to raise_error(failure, says('expected the page not to have element { css: "#status" }, last seen 1'))
      expect { expect { driver.find_elements(css: '#none') }.to have_count(2) }
        .to raise_error(failure, says('expected the block to have count 2, last seen 0'))
    end

    it 'count an element that went away as hidden, and ask for a block when a held one did' do
      held = status
      page.node('status').gone = true
      expect(-> { driver.find_element(id: 'status') }).to be_hidden
      expect(-> { driver.find_element(id: 'status') }).not_to be_visible
      expect { expect(held).to be_visible }.to raise_error(
        failure, 'expected <element> to be visible, but the element is stale; use the block form ' \
                 '(expect { page.element }) so it is found again'
      )
    end

    it 'retry a plain matcher on a block, and say how long they waited' do
      text = later('1 item', '2 items')
      expect { text.call }.to eq('2 items')
      expect { expect { text.call }.not_to eq('2 items') }.to raise_error(failure, /\A\(waited 0\.\d+s\) /)
      expect { expect { driver.find_element(id: 'no') }.to be_nil }
        .to raise_error(Selenium::WebDriver::Error::NoSuchElementError)
    end
  end

  describe 'actions' do
    let(:events) { [] }
    let(:observer) do
      log = events
      Class.new do
        define_method(:action_started) { |**details| log << details }
        define_method(:action_finished) { |_token, **details| log << details }
      end.new
    end

    def button(**values)
      page.add('pay', { id: 'pay' }, tag: 'button', text: 'Pay', attributes: { 'id' => 'pay' }, **values)
      driver.find_element(id: 'pay')
    end

    it 'wait until a button is enabled, then click it and tell the observer' do
      Raider.observer = observer
      button(enabled: later(false, true)).click
      expect(page.commands(:click_element)).to eq(1)
      expect(events.first).to include(action: :click, locator: { strategy: 'id', selector: 'pay' })
      expect(events.last).to include(status: :passed)
      expect(events.last[:retries]).to be_positive
    end

    it 'say what a button was waiting for, and what covers it' do
      expect { button(enabled: false).click }
        .to raise_error(Raider::NotActionable, %r{\Awaited \d+(?:\.\d+)?s for `<button id="pay">Pay</button>` to be enabled\z})
      page.node('pay').enabled = true
      page.node('pay').covering = { 'element' => 'div#cookies', 'x' => 4, 'y' => 8 }
      expect { driver.find_element(id: 'pay').click }.to raise_error(Raider::NotActionable, /`div#cookies` covers it at \(4, 8\)/)
      expect(page.commands(:click_element)).to eq(0)
    end

    it 'click with the pointer when only the slot of a shadow button is in the way' do
      button(covering: { 'element' => 'x-button', 'x' => 1, 'y' => 1 }, shadow: true).click
      expect(page.clicked_by_pointer).to eq(['pay'])
    end

    it 'leave Selenium to refuse a covered button when the checks are off' do
      Raider.actionability = false
      expect { button(covering: { 'element' => 'div', 'x' => 1, 'y' => 1 }).click }
        .to raise_error(Selenium::WebDriver::Error::ElementClickInterceptedError)
      expect(page.clicked_by_pointer).to be_empty
    end

    it 'hold typing back from a hidden field, and typing and clearing from a readonly one' do
      field = button(shown: false)
      expect { field.send_keys('a') }.to raise_error(Raider::NotActionable, /to be visible\z/)
      page.node('pay').shown = true
      page.node('pay').readonly = true
      expect { field.send_keys('a') }.to raise_error(Raider::NotActionable, /to be editable\z/)
      expect { field.clear }.to raise_error(Raider::NotActionable, /to be editable\z/)
      expect([page.commands(:send_keys_to_element), page.commands(:clear_element)]).to eq([0, 0])
    end

    it 'hold typing, clearing and submitting back until the element is shown and enabled' do
      field = button
      { shown: 'be visible', enabled: 'be enabled' }.each do |state, wanted|
        page.node('pay')[state] = false
        [-> { field.send_keys('a') }, -> { field.clear }, -> { field.submit }].each do |action|
          expect(&action).to raise_error(Raider::NotActionable, /to #{wanted}\z/)
        end
        page.node('pay')[state] = true
      end
      sent = %i[send_keys_to_element clear_element submit_element].map { |name| page.commands(name) }
      expect(sent).to eq([0, 0, 0])
    end

    it 'do every action at once with force: true, without waiting for the element to be ready' do
      field = button(enabled: false, shown: false)
      field.click(force: true)
      field.send_keys('a', force: true)
      field.clear(force: true)
      field.submit(force: true)
      sent = %i[click_element send_keys_to_element clear_element submit_element].map { |name| page.commands(name) }
      expect(sent).to eq([1, 1, 1, 1])
    end

    it 'leave a forced click that was intercepted as it is, without clicking by pointer' do
      covered = button(covering: { 'element' => 'x-button', 'x' => 1, 'y' => 1 }, shadow: true)
      expect { covered.click(force: true) }.to raise_error(Selenium::WebDriver::Error::ElementClickInterceptedError)
      expect(page.clicked_by_pointer).to be_empty
    end

    it 'type, clear and submit, and refuse an element that left the page' do
      field = button
      field.send_keys('Ann')
      field.clear
      field.submit
      expect(page.calls.map(&:first)).to include(:send_keys_to_element, :clear_element, :submit_element)
      page.node('pay').gone = true
      clicks = page.commands(:click_element)
      expect { field.click(force: true) }.to raise_error(Selenium::WebDriver::Error::StaleElementReferenceError)
      expect(page.commands(:click_element)).to eq(clicks)
      expect { field.send_keys('x') }.to raise_error(Selenium::WebDriver::Error::StaleElementReferenceError)
    end
  end

  describe 'on a phone' do
    let(:platform) { :ios }
    let(:page) do
      Class.new(Raider::Spec::StandInPage) { def current_context = 'NATIVE_APP' }.new.tap do |screen|
        screen.capabilities = Selenium::WebDriver::Remote::Capabilities.json_create(
          'platformName' => platform.to_s, 'automationName' => 'XCUITest'
        )
      end
    end

    it 'reads a field that only shows its placeholder as empty' do
      page.add('name', { id: 'name' }, text: 'Your name',
                                       attributes: { 'value' => 'Your name', 'placeholderValue' => 'Your name' })
      field = driver.find_element(id: 'name')
      expect(field).to have_value('')
      expect(field).not_to have_text('Your name')
    end

    it 'taps again when the phone says the element was stale before the tap' do
      page.add('ok', { id: 'OK' })
      errors = [Selenium::WebDriver::Error::StaleElementReferenceError.new('gone')]
      page.fail_first(:click_element, *errors)
      driver.find_element(id: 'OK').click
      expect(page.commands(:click_element)).to eq(2)
    end

    # The element can be found again in each of these, so only the runtime stands between it and a second tap.
    def tap_that_goes_stale(**options)
      page.add('buy', { id: 'buy' })
      page.fail_first(:click_element, Selenium::WebDriver::Error::StaleElementReferenceError.new('gone'))
      buy = driver.find_element(id: 'buy')
      expect { buy.click(**options) }.to raise_error(Selenium::WebDriver::Error::StaleElementReferenceError)
      expect(page.commands(:click_element)).to eq(1)
    end

    it 'never repeats a forced tap, which may have happened' do
      tap_that_goes_stale(force: true)
    end

    it 'never repeats a tap with the checks off' do
      Raider.actionability = false
      tap_that_goes_stale
    end

    context 'with an Android phone' do
      let(:platform) { :android }

      it 'never repeats a tap, which may have happened' do
        tap_that_goes_stale
      end
    end

    it 'does not tap again until the element is ready again' do
      page.add('buy', { id: 'buy' }, enabled: -> { page.commands(:click_element).zero? })
      page.fail_first(:click_element, Selenium::WebDriver::Error::StaleElementReferenceError.new('gone'))
      expect { driver.find_element(id: 'buy').click }.to raise_error(Raider::NotActionable, /to be enabled\z/)
      expect(page.commands(:click_element)).to eq(1)
    end

    it 'does not offer roles' do
      expect { driver.find_element(by_role('button')) }
        .to raise_error(Raider::NotSupported, /by_role needs a web context; use accessibility_id on native screens/)
    end

    context 'with Android' do
      let(:platform) { :android }

      it 'reads a button without text by its description, and a field by its text' do
        page.add('cart', { id: 'cart' }, attributes: { 'class' => 'android.widget.Button', 'content-desc' => 'Cart' })
        page.add('email', { id: 'email' }, text: 'Email', attributes: { 'showing-hint' => 'true' })
        expect(driver.find_element(id: 'cart')).to have_text('Cart')
        expect(driver.find_element(id: 'email')).to have_value('')
      end
    end
  end

  it 'lets RAIDER_ settings in the environment win over the project file' do
    Dir.mktmpdir do |dir|
      Dir.mkdir(File.join(dir, 'config'))
      File.write(File.join(dir, 'config', 'config.yml'), "timeout: 2\nstrict: true\n")
      previous = ENV.to_h.slice('RAIDER_TIMEOUT', 'RAIDER_STRICT')
      begin
        ENV.update('RAIDER_TIMEOUT' => '7', 'RAIDER_STRICT' => 'no')
        Dir.chdir(dir) do
          Raider.reset
          expect([Raider.timeout, Raider.strict]).to eq([7, false])
        end
      ensure
        %w[RAIDER_TIMEOUT RAIDER_STRICT].each { |key| ENV[key] = previous[key] }
      end
    end
  end

  it 'reads off, false, 0 and no as off, however they are written' do
    previous = ENV.fetch('RAIDER_STRICT', nil)
    begin
      %w[off False FALSE No OFF 0].each do |word|
        ENV['RAIDER_STRICT'] = word
        expect(Raider.strict).to be(false), "RAIDER_STRICT=#{word} read as on"
      end
      ENV['RAIDER_STRICT'] = 'True'
      expect(Raider.strict).to be(true)
    ensure
      ENV['RAIDER_STRICT'] = previous
    end
  end

  it 'keeps the shorter time limit of a find inside a longer wait' do
    Raider.timeout = 0.2
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    expect { Raider::Wait.until(timeout: 5) { driver.find_element(id: 'never') } }
      .to raise_error(Selenium::WebDriver::Error::NoSuchElementError)
    expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 2
  end

  it 'refuses to be loaded after a driver was made, saying what to do' do
    script = <<~RUBY
      require 'selenium-webdriver'
      bridge = Selenium::WebDriver::Remote::Bridge.allocate
      begin
        require 'ruby_raider/runtime'
        puts 'loaded'
      rescue Raider::Error => e
        puts e.message
      end
    RUBY
    out, = Open3.capture2e(RbConfig.ruby, '-I', File.expand_path('../../../lib', __dir__), '-e', script)
    expect(out).to eq("require 'ruby_raider/runtime' before creating the driver\n")
  end

  it 'reads its settings from the project, and names the file it cannot read' do
    Dir.mktmpdir do |dir|
      Dir.mkdir(File.join(dir, 'config'))
      config = File.join(dir, 'config', 'config.yml')
      Dir.chdir(dir) do
        File.write(config, "timeout: 2\nstrict: false\n")
        Raider.reset
        expect([Raider.timeout, Raider.strict, Raider.actionability]).to eq([2, false, true])
        File.write(config, "timeout: [\n")
        Raider.reset
        expect { Raider.timeout }.to raise_error(Raider::Error, %r{\Acannot read config/config\.yml: })
      end
    end
  end
end
# rubocop:enable RSpec/MultipleExpectations
