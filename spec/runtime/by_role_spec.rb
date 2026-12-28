# frozen_string_literal: true

require 'rspec'
require_relative '../../lib/ruby_raider/runtime'

RSpec.describe 'Raider.by_role' do
  it 'returns just the role for a bare role' do
    expect(Raider.by_role('button')).to eq(role: ['button'])
  end

  it 'adds the name option' do
    expect(Raider.by_role('button', name: 'Save')).to eq(role: ['button', { name: 'Save' }])
  end

  it 'adds exact and include_hidden only when set' do
    expect(Raider.by_role('link', name: 'Home', exact: true, include_hidden: true))
      .to eq(role: ['link', { name: 'Home', exact: true, include_hidden: true }])
    expect(Raider.by_role('link', include_hidden: true)).to eq(role: ['link', { include_hidden: true }])
  end

  it 'carries a heading level' do
    expect(Raider.by_role('heading', name: 'Intro', level: 2)).to eq(role: ['heading', { name: 'Intro', level: 2 }])
  end

  it 'rejects a level on another role or outside 1 to 6' do
    expect { Raider.by_role('button', level: 1) }.to raise_error(ArgumentError, /heading/)
    expect { Raider.by_role('heading', level: 0) }.to raise_error(ArgumentError, /1 to 6/)
    expect { Raider.by_role('heading', level: '2') }.to raise_error(ArgumentError, /1 to 6/)
  end

  it 'stringifies a symbol role' do
    expect(Raider.by_role(:heading)).to eq(role: ['heading'])
  end

  it 'rejects an unknown role' do
    expect { Raider.by_role('foo') }
      .to raise_error(ArgumentError, "unknown role 'foo'; roles are the ARIA role names such as button, link, textbox")
  end

  it 'rejects a non-String name' do
    expect { Raider.by_role('button', name: /Save/) }.to raise_error(ArgumentError)
  end

  it 'carries the filters it is given' do
    remove = Raider.by_role('button', name: 'Remove')
    expect(Raider.by_role('listitem', has_text: 'Tea', has: remove, nth: -1))
      .to eq(role: ['listitem', { has_text: 'Tea', has: remove, nth: -1 }])
  end

  it 'takes a list of roles' do
    expect(Raider.by_role([:button, 'link'], name: 'Pay')).to eq(role: [%w[button link], { name: 'Pay' }])
    expect { Raider.by_role([]) }.to raise_error(ArgumentError, /empty/)
    expect { Raider.by_role(%w[button foo]) }.to raise_error(ArgumentError, /unknown role 'foo'/)
    expect { Raider.by_role(%w[heading button], level: 1) }.to raise_error(ArgumentError, /not 'button'/)
  end

  it 'rejects filters it cannot use' do
    expect { Raider.by_role('row', has_text: ' ') }.to raise_error(ArgumentError, /has_text/)
    expect { Raider.by_role('row', has_text: /Ada/) }.to raise_error(ArgumentError, /has_text/)
    expect { Raider.by_role('row', nth: '1') }.to raise_error(ArgumentError, /nth/)
  end

  it 'rejects an option it does not know in a hand-written locator' do
    expect { Raider::RoleLocator.read(['row', { 'hasText' => 'Ada' }]) }.to raise_error(ArgumentError, /unknown option hasText/)
  end

  it 'rejects a has: it cannot use' do
    [{ xpath: '//a' }, { css: '' }, 'button', {}, { css: 'a', role: 'b' }].each do |bad|
      expect { Raider.by_role('row', has: bad) }.to raise_error(ArgumentError, /has:/)
    end
    expect { Raider.by_role('row', has: Raider.by_role('cell', nth: 1)) }.to raise_error(ArgumentError, /nth:/)
    expect { Raider.by_role('row', has: { role: ['nope'] }) }.to raise_error(ArgumentError, /unknown role/)
  end

  it 'has a frozen ROLES list' do
    expect(Raider::ROLES).to be_frozen.and include('button', 'generic')
  end

  it 'is available on Raider::Helpers' do
    helper = Object.new.extend(Raider::Helpers)
    expect(helper.by_role('tab', name: 'One')).to eq(role: ['tab', { name: 'One' }])
  end
end
