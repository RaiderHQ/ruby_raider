# frozen_string_literal: true

# rubocop:disable RSpec/MultipleExpectations
require 'rspec'
require_relative '../../../lib/ruby_raider/runtime'
require_relative '../../../lib/ruby_raider/runtime/rspec'
require_relative '../support/browser'

# Every check a user can write, passing and failing on a real page, with the message the user reads.
RSpec.describe 'What each Raider check says in a real browser', :browser do
  include Raider::Matchers

  let(:driver) { Raider::Spec::Browser.driver }

  before do
    Raider.reset
    Raider.timeout = 2
    Raider::Spec::Browser.open('checks.html')
  end

  after { Raider.reset }

  after(:all) { Raider::Spec::Browser.quit } # rubocop:disable RSpec/BeforeAfterAll

  def el(id) = driver.find_element(id: id)
  def rows = -> { driver.find_elements(css: '.row') }

  def self.check(name, subject, passing, failing, message, negated_passing: failing, negated_failing: passing)
    describe name do
      let(:actual) { instance_exec(&subject) }

      it 'passes when the page shows it' do
        expect(actual).to instance_exec(&passing)
      end

      it 'fails with what was last seen when the page does not show it' do
        matcher = instance_exec(&failing)
        expect { expect(actual).to matcher }
          .to raise_error(RSpec::Expectations::ExpectationNotMetError, message.first)
      end

      it 'passes negated when the page does not show it' do
        expect(actual).not_to instance_exec(&negated_passing)
      end

      it 'fails negated with what was last seen when the page shows it' do
        matcher = instance_exec(&negated_failing)
        expect { expect(actual).not_to matcher }
          .to raise_error(RSpec::Expectations::ExpectationNotMetError, message.last)
      end
    end
  end

  # The whole message; only the time waited varies.
  def self.says(text) = /\A#{Regexp.escape(text)} after \d+(\.\d+)?s\z/

  heading = '<h1 id="heading">Order received</h1>'
  check 'have_text', -> { el('heading') }, -> { have_text('Order received') }, -> { have_text('Refunded', wait: 0.2) },
        [says(%(expected #{heading} to have text "Refunded", last seen "Order received")),
         says(%(expected #{heading} not to have text "Order received", last seen "Order received"))],
        negated_failing: -> { have_text('Order received', wait: 0.2) }

  check 'have_text with exact: true', -> { el('heading') }, -> { have_text('Order received', exact: true) },
        -> { have_text('Order', exact: true, wait: 0.2) },
        [says(%(expected #{heading} to have exact text "Order", last seen "Order received")),
         says(%(expected #{heading} not to have exact text "Order received", last seen "Order received"))],
        negated_failing: -> { have_text('Order received', exact: true, wait: 0.2) }

  check 'have_value', -> { el('name') }, -> { have_value('Ann') }, -> { have_value('Bob', wait: 0.2) },
        [says(%(expected <input id="name"> to have value "Bob", last seen "Ann")),
         says(%(expected <input id="name"> not to have value "Ann", last seen "Ann"))],
        negated_failing: -> { have_value('Ann', wait: 0.2) }

  check 'have_attribute with a value', -> { el('name') }, -> { have_attribute('type', 'text') },
        -> { have_attribute('type', 'email', wait: 0.2) },
        [says(%(expected <input id="name"> to have attribute "type" "email", last seen "text")),
         says(%(expected <input id="name"> not to have attribute "type" "text", last seen "text"))],
        negated_failing: -> { have_attribute('type', 'text', wait: 0.2) }

  check 'have_attribute by name alone', -> { el('locked') }, -> { have_attribute('disabled') },
        -> { have_attribute('data-role', wait: 0.2) },
        [says('expected <button id="locked">Locked</button> to have attribute "data-role", last seen nil'),
         says('expected <button id="locked">Locked</button> not to have attribute "disabled", last seen "true"')],
        negated_failing: -> { have_attribute('disabled', wait: 0.2) }

  check 'be_visible', -> { el('save') }, -> { be_visible }, -> { be_hidden(wait: 0.2) },
        [says('expected <button id="save">Save</button> to be hidden, last seen visible'),
         says('expected <button id="save">Save</button> not to be visible, last seen visible')],
        negated_failing: -> { be_visible(wait: 0.2) }

  check 'be_hidden', -> { el('secret') }, -> { be_hidden }, -> { be_visible(wait: 0.2) },
        [says('expected <p id="secret"> to be visible, last seen hidden'),
         says('expected <p id="secret"> not to be hidden, last seen hidden')],
        negated_failing: -> { be_hidden(wait: 0.2) }

  check 'be_enabled', -> { el('save') }, -> { be_enabled }, -> { be_disabled(wait: 0.2) },
        [says('expected <button id="save">Save</button> to be disabled, last seen enabled'),
         says('expected <button id="save">Save</button> not to be enabled, last seen enabled')],
        negated_failing: -> { be_enabled(wait: 0.2) }

  check 'be_disabled', -> { el('locked') }, -> { be_disabled }, -> { be_enabled(wait: 0.2) },
        [says('expected <button id="locked">Locked</button> to be enabled, last seen disabled'),
         says('expected <button id="locked">Locked</button> not to be disabled, last seen disabled')],
        negated_failing: -> { be_disabled(wait: 0.2) }

  check 'be_checked on a ticked box', -> { el('terms') }, -> { be_checked }, -> { be_hidden(wait: 0.2) },
        [says('expected <input id="terms"> to be hidden, last seen visible'),
         says('expected <input id="terms"> not to be checked, last seen checked')],
        negated_failing: -> { be_checked(wait: 0.2) }

  it 'says an unticked box is unchecked' do
    expect(el('news')).not_to be_checked
    expect { expect(el('news')).to be_checked(wait: 0.2) }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError,
                      /\Aexpected <input id="news"> to be checked, last seen unchecked after /)
  end

  check 'have_element', -> { driver }, -> { have_element(css: '.row') }, -> { have_element(css: '.gone', wait: 0.2) },
        [says('expected the page to have element { css: ".gone" }, last seen 0'),
         says('expected the page not to have element { css: ".row" }, last seen 3')],
        negated_failing: -> { have_element(css: '.row', wait: 0.2) }

  check 'have_css', -> { driver }, -> { have_css('#save') }, -> { have_css('#send', wait: 0.2) },
        [says('expected the page to have element { css: "#send" }, last seen 0'),
         says('expected the page not to have element { css: "#save" }, last seen 1')],
        negated_failing: -> { have_css('#save', wait: 0.2) }

  check 'have_xpath', -> { driver }, -> { have_xpath('//li') }, -> { have_xpath('//table', wait: 0.2) },
        [says('expected the page to have element { xpath: "//table" }, last seen 0'),
         says('expected the page not to have element { xpath: "//li" }, last seen 3')],
        negated_failing: -> { have_xpath('//li', wait: 0.2) }

  check 'have_count', -> { rows }, -> { have_count(3) }, -> { have_count(4, wait: 0.2) },
        [says('expected the block to have count 4, last seen 3'),
         says('expected the block not to have count 3, last seen 3')],
        negated_failing: -> { have_count(3, wait: 0.2) }

  check 'have_title', -> { driver }, -> { have_title('Checks page') }, -> { have_title('Basket', wait: 0.2) },
        [says('expected the page to have title "Basket", last seen "Checks page"'),
         says('expected the page not to have title "Checks page", last seen "Checks page"')],
        negated_failing: -> { have_title('Checks page', wait: 0.2) }

  describe 'have_url' do
    let(:url) { Raider::Spec::Browser.fixture_url('checks.html') }

    it 'passes for the whole address or a pattern, and says both addresses when it fails' do
      expect(driver).to have_url(url)
      expect(driver).to have_url(/checks\.html\z/)
      expect(driver).not_to have_url('checks.html')
      expect { expect(driver).to have_url('checks.html', wait: 0.2) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError,
                        self.class.superclass.says(%(expected the page to have url "checks.html", last seen #{url.inspect})))
      expect { expect(driver).not_to have_url(url, wait: 0.2) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError,
                        /\Aexpected the page not to have url #{Regexp.escape(url.inspect)}, last seen /)
    end
  end

  describe 'a pattern that does not match' do
    before { Raider.timeout = 0.2 }

    def fails_with(subject, matcher, text)
      expect { expect(subject).to matcher }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError, self.class.superclass.says(text))
    end

    it 'fails a text, value or attribute check, naming the pattern and what was seen' do
      fails_with(el('heading'), have_text(/refunded/),
                 'expected <h1 id="heading">Order received</h1> to have text /refunded/, last seen "Order received"')
      fails_with(el('name'), have_value(/Bob/), 'expected <input id="name"> to have value /Bob/, last seen "Ann"')
      fails_with(el('name'), have_attribute('type', /email/),
                 'expected <input id="name"> to have attribute "type" /email/, last seen "text"')
    end

    it 'fails a title or url check, naming the pattern and what was seen' do
      url = Raider::Spec::Browser.fixture_url('checks.html')
      fails_with(driver, have_title(/Basket/), 'expected the page to have title /Basket/, last seen "Checks page"')
      fails_with(driver, have_url(/refunded/), "expected the page to have url /refunded/, last seen #{url.inspect}")
    end
  end

  describe 'capital letters' do
    it 'count in every check against a string' do
      {
        el('heading') => [have_text('order received', wait: 0.2), have_text('ORDER RECEIVED', exact: true, wait: 0.2)],
        el('name') => [have_value('ann', wait: 0.2), have_attribute('type', 'Text', wait: 0.2)],
        driver => [have_title('checks page', wait: 0.2),
                   have_url(Raider::Spec::Browser.fixture_url('checks.html').upcase, wait: 0.2)]
      }.each do |subject, matchers|
        matchers.each do |matcher|
          expect { expect(subject).to matcher }.to raise_error(RSpec::Expectations::ExpectationNotMetError)
        end
      end
    end
  end

  describe 'checks on things that are missing or replaced' do
    it 'counts an element that never appears as hidden and not visible, and says it was not found otherwise' do
      missing = -> { driver.find_element(id: 'nowhere') }
      Raider.timeout = 0.3
      expect(missing).to be_hidden
      expect(missing).not_to be_visible
      expect { expect(missing).to be_visible(wait: 0.2) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError,
                        /\Aexpected the block to be visible, last seen: not found after /)
    end

    it 'tells the user to use a block when the element they hold was removed' do
      button = el('save')
      driver.execute_script('arguments[0].remove()', button)
      expect { expect(button).to have_text('Save', wait: 0.2) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError,
                        'expected <element> to have text "Save", but the element is stale; use the block form ' \
                        '(expect { page.element }) so it is found again')
    end

    it 'reads an array once, without waiting' do
      items = driver.find_elements(css: '.row')
      expect(items).to have_count(3)
      expect { expect(items).to have_count(2, wait: 5) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError, /\Aexpected the array to have count 2, last seen 3 after 0(\.0\d*)?s\z/)
    end

    it 'joins checks with and / or' do
      expect(el('save')).to be_visible.and be_enabled
      expect(el('save')).to be_hidden(wait: 0.2).or have_text('Save')
      expect { expect(el('save')).to be_visible.and be_disabled(wait: 0.2) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError, /to be disabled, last seen enabled/)
    end

    it 'refuses have_element without one clear locator' do
      expect { have_element }.to raise_error(ArgumentError, 'have_element needs a locator')
      expect { have_element({ id: 'a' }, css: 'b') }
        .to raise_error(ArgumentError, 'have_element takes a locator, not both a hash and keywords')
    end
  end

  # An ordinary RSpec matcher on a block is retried until it holds.
  describe 'a plain matcher on a block' do
    let(:heading) { -> { el('heading').text } }

    before { Raider.timeout = 0.4 }

    it 'passes once the page catches up' do
      driver.execute_script("setTimeout(() => document.title = 'Paid', 150)")
      expect { driver.title }.to eq('Paid')
      expect { driver.title }.not_to eq('Checks page')
      expect { driver.title }.to_not eq('Checks page') # rubocop:disable RSpec/NotToNot -- users write both
    end

    it 'says how long it waited and what it got' do
      expect { expect { driver.title }.to eq('Paid') }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError, /\A\(waited 0\.\d+s\) .*expected: "Paid".*got: "Checks page"/m)
      expect { expect { driver.title }.not_to eq('Checks page') }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError, /\A\(waited 0\.\d+s\) .*"Checks page"/m)
    end

    it 'raises the lookup error when the element never appears' do
      expect { expect { el('nowhere').text }.to eq('x') }
        .to raise_error(Selenium::WebDriver::Error::NoSuchElementError, /no such element: \{ id: "nowhere" \}/)
    end
  end
end
# rubocop:enable RSpec/MultipleExpectations
