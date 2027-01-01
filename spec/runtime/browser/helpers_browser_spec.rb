# frozen_string_literal: true

# rubocop:disable RSpec/MultipleExpectations
require 'rspec'
require 'tmpdir'
require_relative '../../../lib/ruby_raider/runtime'
require_relative '../support/browser'

# Strict mode, actionability, settings and the observer, as a test on a real page meets them.
RSpec.describe 'Raider strict mode, actions and settings in a real browser', :browser do
  let(:driver) { Raider::Spec::Browser.driver }
  let(:events) { [] }
  let(:observer) do
    log = events
    Class.new do
      define_method(:action_started) { |**details| log << [:started, details] && :token }
      define_method(:action_ready) { |token, **| log << [:ready, token] }
      define_method(:action_finished) { |_token, **details| log << [:finished, details] }
    end.new
  end

  def with_env(values)
    previous = values.keys.to_h { |key| [key, ENV.fetch(key, nil)] }
    ENV.update(values)
    yield
  ensure
    ENV.update(previous)
  end

  before do
    Raider.reset
    Raider.timeout = 1
    Raider::Spec::Browser.open('checks.html')
  end

  after { Raider.reset }

  after(:all) { Raider::Spec::Browser.quit } # rubocop:disable RSpec/BeforeAfterAll

  it 'refuses a locator that matches more than one element, naming them' do
    expect { driver.find_element(css: '.row') }.to raise_error(
      Raider::AmbiguousMatch,
      '`{ css: ".row" }` matched 3 elements: `<li class="row">One</li>`, `<li class="row">Two</li>`, ' \
      '`<li class="row">Three</li>` (+0 more); use find_elements, or narrow the locator'
    )
    expect { driver.first(css: '.row') }.to raise_error(Raider::AmbiguousMatch)
    expect(driver.find_elements(css: '.row').first.text).to eq('One')
    Raider.strict = false
    expect(driver.find_element(css: '.row').text).to eq('One')
  end

  it 'refuses a locator that matches exactly two elements' do
    expect { driver.find_element(css: 'input[type=checkbox]') }
      .to raise_error(Raider::AmbiguousMatch, /matched 2 elements: .*\(\+0 more\)/)
  end

  it 'finds by role, label and text, and says which role is missing' do
    expect(driver.find_element(Raider.by_role('button', name: 'Save')).attribute('id')).to eq('save')
    expect(driver.find_element(text: 'Three').attribute('class')).to eq('row')
    Raider.timeout = 0.2
    expect { driver.find_element(Raider.by_role('dialog')) }
      .to raise_error(Selenium::WebDriver::Error::NoSuchElementError, /\Ano such element: by_role\('dialog'\) \(waited /)
  end

  it 'reads strictness, actions and the test id from config/config.yml' do
    Dir.mktmpdir do |dir|
      Dir.mkdir(File.join(dir, 'config'))
      File.write(File.join(dir, 'config', 'config.yml'),
                 "strict: 'off'\nactionability: false\ntimeout: '0.5'\ntest_id_attribute: id\n")
      Dir.chdir(dir) do
        Raider.reset
        expect(driver.find_element(css: '.row').text).to eq('One')
        expect(driver.find_element(test_id: 'save').text).to eq('Save')
        expect(Raider.timeout).to eq(0.5)
        # A covered button: without the checks Selenium's own refusal comes through at once.
        expect { driver.find_element(id: 'under').click }
          .to raise_error(Selenium::WebDriver::Error::ElementClickInterceptedError)
      end
    end
  end

  it 'lets RAIDER_ settings in the environment win over config/config.yml' do
    Dir.mktmpdir do |dir|
      Dir.mkdir(File.join(dir, 'config'))
      File.write(File.join(dir, 'config', 'config.yml'),
                 "strict: true\nactionability: true\ntimeout: 9\ntest_id_attribute: class\n")
      Dir.chdir(dir) do
        with_env('RAIDER_STRICT' => 'off', 'RAIDER_ACTIONABILITY' => 'false', 'RAIDER_TIMEOUT' => '0.5',
                 'RAIDER_TEST_ID_ATTRIBUTE' => 'id') do
          Raider.reset
          expect(driver.find_element(css: '.row').text).to eq('One')
          expect(driver.find_element(test_id: 'save').text).to eq('Save')
          expect(Raider.timeout).to eq(0.5)
          expect { driver.find_element(id: 'under').click }
            .to raise_error(Selenium::WebDriver::Error::ElementClickInterceptedError)
        end
      end
    end
  end

  it 'says what covers a button it could not click' do
    expect { driver.find_element(id: 'under').click }.to raise_error(
      Raider::NotActionable,
      %r{\Awaited \d+(\.\d+)?s for `<button id="under">Under</button>` to receive events; `div#cover` covers it at \(\d+, \d+\)}
    )
  end

  it 'says what a disabled button is waiting for, and clicks it with force: true without an error' do
    expect { driver.find_element(id: 'locked').click }
      .to raise_error(Raider::NotActionable, %r{for `<button id="locked">Locked</button>` to be enabled\z})
    expect { driver.find_element(id: 'locked').click(force: true) }.not_to raise_error
  end

  it 'holds typing back from a hidden field, and clearing from a readonly one' do
    Raider.timeout = 0.3
    expect { driver.find_element(id: 'hidden-field').send_keys('a') }
      .to raise_error(Raider::NotActionable, /to be visible\z/)
    expect { driver.find_element(id: 'fixed').clear }.to raise_error(Raider::NotActionable, /to be editable\z/)
    expect(driver.find_element(id: 'fixed').attribute('value')).to eq('Fixed')
  end

  it 'clicks a shadow button whose slot shows the text of its host' do
    inner = driver.find_element(id: 'slot-host').shadow_root.find_element(css: '#inner')
    inner.click
    expect(driver.execute_script('return window.bought')).to be(true)
  end

  it 'types, clears and submits only once the field can take it' do
    field = driver.find_element(id: 'name')
    field.clear
    field.send_keys('Zoe')
    expect(field.attribute('value')).to eq('Zoe')
    expect { driver.find_element(id: 'locked').submit }.to raise_error(Raider::NotActionable, /to be enabled/)
  end

  it 'tells an observer about each action, with where the element was found and how it ended' do
    Raider.observer = observer
    list = driver.find_element(css: 'ul')
    list.find_elements(tag_name: 'li').first.click
    expect(events.map(&:first)).to eq(%i[started ready finished])
    expect(events.first.last).to include(action: :click, locator: { strategy: 'tag_name', selector: 'li' },
                                         within: [{ strategy: 'css', selector: 'ul' }], args: nil)
    expect(events[1].last).to eq(:token)
    expect(events.last.last).to include(status: :passed, error: nil)

    events.clear
    expect { driver.find_element(Raider.by_role('button', name: 'Locked')).click }.to raise_error(Raider::NotActionable)
    expect(events.first.last[:locator]).to eq(strategy: 'role', selector: 'button, name: Locked')
    expect(events.last.last).to include(status: :failed, error: an_instance_of(Raider::NotActionable))
    expect(events.last.last[:retries]).to be_positive
  end

  it 'switches a broken observer off and lets the test go on' do
    Raider.observer = Class.new { def action_started(**) = raise('boom') }.new
    expect { driver.find_element(id: 'save').click }.to output("[raider] observer stopped: RuntimeError: boom\n").to_stderr
    expect(Raider.observer).to be_nil
  end
end
# rubocop:enable RSpec/MultipleExpectations
