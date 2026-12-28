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

    it 'reads line breaks as spaces and button inputs by their caption' do
      expect(ids(by_role('listitem', has_text: 'Grace Hopper'))).to eq(['t-br'])
      expect(ids(by_role('listitem', has_text: 'Delete it'))).to eq(['t-input'])
    end

    it 'leaves out closed details, svg titles, media fallback and text made invisible' do
      expect(['Secret part', 'Pencil', 'No video', 'Ghost'].flat_map { |text| ids(by_role('listitem', has_text: text)) }).to be_empty
      expect(ids(by_role('listitem', has_text: 'More'))).to eq(['t-details'])
      expect(ids(by_role('listitem', has_text: 'Solid'))).to eq(['t-vis'])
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

    it 'passes include_hidden on to what it looks for' do
      expect(ids(by_role('row', has: by_role('button', name: 'Undo')))).to be_empty
      expect(ids(by_role('row', has: by_role('button', name: 'Undo'), include_hidden: true))).to eq(['hidden-row'])
    end

    it 'takes :scope for a direct child' do
      expect(ids(by_role('row', has: { css: ':scope > th' }))).to eq(['p-head'])
    end

    it 'fails at once on a css that is not valid, at any depth and with nothing to filter' do
      expect { ids(by_role('alert', has: by_role('log', has: { css: '::nope(' }))) }
        .to raise_error(Selenium::WebDriver::Error::WebDriverError, /not a valid selector/)
    end
  end

  describe 'nth:' do
    it 'picks one after the other filters, from either end' do
      expect(ids(by_role('row', has_text: 'Guest', nth: 0))).to eq(['p-bob'])
      expect(ids(by_role('row', nth: -1), driver.find_element(id: 'people'))).to eq(['p-cyd'])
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
      expect(ids(by_role('button', name: 'Help', nth: -1))).to eq(['after'])
    end

    it 'searches the shadow root of the scope element' do
      expect(ids(by_role('button', name: 'save'), driver.find_element(id: 'card'))).to eq(['deep'])
    end

    it 'clicks a button that shows its label through a slot' do
      driver.find_element(by_role('button', name: 'Save order')).click
      expect(driver.find_element(css: 'body').attribute('data-saved')).to eq('1')
    end

    it 'still refuses such a button when something covers it' do
      Raider.timeout = 0.5
      expect { driver.find_element(by_role('button', name: 'Covered order')).click }
        .to raise_error(Raider::NotActionable, /`div#veil` covers it/)
    ensure
      Raider.reset
    end

    it 'gives roles by what is around the shadow root' do
      expect(ids(by_role('banner'))).to eq(['page-header'])
      expect(ids(by_role('gridcell'))).to eq(['grid-td'])
    end

    it 'finds slotted elements through the element that shows them, in the order shown' do
      list = driver.find_element(by_role('list', has: by_role('button', name: 'Ask')))
      expect(list.attribute('id')).to eq('shadow-ul')
      expect(ids(by_role('listitem'), list)).to eq(['li-1'])
      expect(ids(by_role('list', has: { css: '#li-help' }))).to eq(['shadow-ul'])
      expect(ids(by_role('button'), driver.find_element(id: 'order'))).to eq(%w[first mid last])
    end

    it 'finds children no slot shows with include_hidden: true' do
      expect(ids(by_role('button', name: 'Lost', include_hidden: true))).to eq(['unslotted'])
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
