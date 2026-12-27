# frozen_string_literal: true

require 'rspec'
require_relative '../../../lib/ruby_raider/runtime'
require_relative '../support/browser'

RSpec.describe 'Role filters and shadow DOM', :browser do
  include Raider::Helpers

  let(:driver) { Raider::Spec::Browser.driver }

  before(:all) { Raider::Spec::Browser.open('filters.html') } # rubocop:disable RSpec/BeforeAfterAll

  after(:all) { Raider::Spec::Browser.quit } # rubocop:disable RSpec/BeforeAfterAll

  def ids(locator, scope = driver)
    Raider::Wait.immediately { scope.find_elements(locator) }.map { |element| element.attribute('id') }
  end

  describe 'has_text:' do
    it 'finds the row a person would call by that text, whatever its case and spacing' do
      expect(ids(by_role('row', has_text: 'bob lee'))).to eq(['p-bob'])
    end

    it 'ignores hidden text, scripts, typed values and options not selected' do
      expect(ids(by_role('row', has_text: 'Ada'))).to eq(['p-ada'])
      expect(ids(by_role('row', has_text: 'Active'))).to eq(['p-cyd'])
    end

    it 'reads hidden text with include_hidden: true' do
      expect(ids(by_role('row', has_text: 'Ada', include_hidden: true))).to eq(%w[p-ada p-cyd])
    end

    it 'keeps the text of neighbouring cells apart' do
      expect(ids(by_role('row', has_text: 'AdaAdmin'))).to be_empty
    end
  end

  describe 'has:' do
    it 'keeps the elements with that role inside' do
      expect(ids(by_role('listitem', has: by_role('button', name: 'Remove')))).to eq(['c-milk'])
      expect(ids(by_role('listitem', has: by_role(%w[button link], name: 'Remove')))).to eq(%w[c-tea c-milk])
    end

    it 'takes css, and nests' do
      expect(ids(by_role('row', has: { css: 'i.badge' }))).to eq(['p-bob'])
      expect(ids(by_role('table', has: by_role('row', has: { css: 'i.badge' })))).to eq(['people'])
    end

    it 'fails at once on a css that is not valid, even with nothing to filter' do
      expect { ids(by_role('alert', has: { css: '::nope(' })) }
        .to raise_error(Selenium::WebDriver::Error::WebDriverError, /not a valid selector/)
    end
  end

  describe 'nth:' do
    it 'picks one after the other filters, from either end' do
      expect(ids(by_role('row', has_text: 'Guest', nth: 0))).to eq(['p-bob'])
      expect(ids(by_role('row', nth: -1))).to eq(['p-cyd'])
      expect(ids(by_role('row', nth: 9))).to be_empty
      expect(ids(by_role('row', nth: -9))).to be_empty
    end

    it 'passes strict mode' do
      expect { driver.find_element(by_role('row')) }.to raise_error(Raider::AmbiguousMatch)
      expect(driver.find_element(by_role('row', nth: 1)).attribute('id')).to eq('p-ada')
    end

    it 'waits until that many exist' do
      driver.execute_script("setTimeout(function () { document.getElementById('late').innerHTML = " \
                            "'<p role=\"note\">a</p><p role=\"note\" id=\"second\">b</p>' }, 300)")
      expect(driver.find_element(by_role('note', nth: 1)).attribute('id')).to eq('second')
    end
  end

  it 'finds the button of one row by scoping' do
    row = driver.find_element(by_role('row', has_text: 'Bob'))
    expect(ids(by_role('button', name: 'Edit'), row)).to eq(['edit-bob'])
  end

  describe 'shadow DOM' do
    it 'looks into nested open roots, in document order' do
      expect(ids(by_role('button', name: 'Deep save'))).to eq(['deep'])
      expect(ids(by_role('button', nth: -1))).to eq(['after'])
    end

    it 'searches the shadow root of the scope element' do
      expect(ids(by_role('button', name: 'save'), driver.find_element(id: 'card'))).to eq(['deep'])
    end

    it 'clicks what it found' do
      expect { driver.find_element(by_role('button', name: 'Deep save')).click }.not_to raise_error
    end

    it 'leaves out hidden hosts and children no slot shows' do
      expect(ids(by_role('listitem', has: by_role('button', name: 'Deep')))).to eq(['in-shadow'])
      expect(ids(by_role('button', name: 'Lost'))).to be_empty
      expect(ids(by_role('button', name: 'Help', exact: true))).to eq(['slotted-button'])
    end

    it 'reads text and css through shadow roots and slots' do
      expect(ids(by_role('listitem', has_text: 'Slotted Help Deep save'))).to eq(['in-shadow'])
      expect(ids(by_role('listitem', has: { css: '.badge' }))).to eq(['in-shadow'])
      expect(ids(by_role('listitem', has_text: 'Fallback'))).to be_empty
    end
  end
end
