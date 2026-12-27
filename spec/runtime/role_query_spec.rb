# frozen_string_literal: true

require 'rspec'
require_relative '../../lib/ruby_raider/runtime'
require_relative 'support/fake_bridge'

RSpec.describe 'Raider::RoleQuery' do
  let(:bridge) { Raider::Spec::FakeBridge.new }
  let(:elements) { %w[a b] }
  let(:missing) { Selenium::WebDriver::Error::JavascriptError.new('ReferenceError: window.__raider is undefined') }

  it 'queries once when the engine is already installed' do
    bridge.script_results << elements
    expect(Raider::RoleQuery.run(bridge, nil, 'button', {})).to eq(elements)
    expect(bridge.script_calls.length).to eq(1)
    expect(bridge.script_calls.first.first).to eq(Raider::RoleFinder::QUERY)
  end

  it 'installs the engine once and re-runs the query when it is missing' do
    bridge.script_results.push(missing, elements)
    expect(Raider::RoleQuery.run(bridge, nil, 'button', {})).to eq(elements)
    expect(bridge.script_calls.length).to eq(2)
    expect(bridge.script_calls.last.first).to start_with(Raider::RoleFinder::ENGINE)
    expect(bridge.script_calls.last.first).to end_with(Raider::RoleFinder::QUERY)
  end

  it 'installs the engine on the Chromium-style missing-engine error' do
    bridge.script_results.push(Selenium::WebDriver::Error::JavascriptError.new('javascript error: __raider not installed'),
                               elements)
    expect(Raider::RoleQuery.run(bridge, nil, 'button', {})).to eq(elements)
    expect(bridge.script_calls.length).to eq(2)
  end

  it 'guards the query so a missing engine throws a fixed message' do
    expect(Raider::RoleFinder::QUERY).to include('__raider not installed')
  end

  it 'does not retry beyond the install run' do
    bridge.script_results.push(missing, missing)
    expect { Raider::RoleQuery.run(bridge, nil, 'button', {}) }
      .to raise_error(Selenium::WebDriver::Error::JavascriptError)
    expect(bridge.script_calls.length).to eq(2)
  end

  it 'propagates an unrelated JavascriptError' do
    bridge.script_results << Selenium::WebDriver::Error::JavascriptError.new('TypeError: boom')
    expect { Raider::RoleQuery.run(bridge, nil, 'button', {}) }
      .to raise_error(Selenium::WebDriver::Error::JavascriptError, /boom/)
    expect(bridge.script_calls.length).to eq(1)
  end

  it 'passes the scope, role and camelCase options' do
    bridge.script_results << elements
    Raider::RoleQuery.run(bridge, :scope, 'link', name: 'Save', exact: true, include_hidden: true)
    expect(bridge.script_calls.first.drop(1))
      .to eq([:scope, 'link', { 'name' => 'Save', 'exact' => true, 'includeHidden' => true, 'level' => nil }])
  end

  it 'always carries all four option keys' do
    bridge.script_results << elements
    Raider::RoleQuery.run(bridge, nil, 'link', {})
    expect(bridge.script_calls.first.last).to eq('name' => nil, 'exact' => false, 'includeHidden' => false,
                                                 'level' => nil)
  end

  it 'carries the filters, a nested role included' do
    bridge.script_results << elements
    has = Raider.by_role('cell', name: 'Ada', has: { css: '.x' })
    Raider::RoleQuery.run(bridge, nil, %w[row listitem], has_text: 'Tea', has: has, nth: 0)
    nested = { 'name' => 'Ada', 'exact' => false, 'includeHidden' => false, 'level' => nil, 'has' => { 'css' => '.x' } }
    expect(bridge.script_calls.first.drop(2))
      .to eq([%w[row listitem], { 'name' => nil, 'exact' => false, 'includeHidden' => false, 'level' => nil,
                                  'hasText' => 'Tea', 'has' => { 'role' => 'cell', 'options' => nested }, 'nth' => 0 }])
  end

  it 'reads filters in the locator as errors and traces show it' do
    args = [Raider.by_role(%w[row listitem], has: Raider.by_role('button', name: 'Remove'), nth: 1)]
    expect(Raider::Locator.describe(args))
      .to eq(%q{by_role(['row', 'listitem'], has: by_role('button', name: "Remove"), nth: 1)})
    expect(Raider::Observer.send(:role_text, args)).to eq(%q{row or listitem, has: by_role('button', name: "Remove"), nth: 1})
  end

  it 'carries the heading level' do
    bridge.script_results << elements
    Raider::RoleQuery.run(bridge, nil, 'heading', level: 3)
    expect(bridge.script_calls.first.last).to include('level' => 3)
  end

  it 'exposes the engine source as a frozen string' do
    expect(Raider::RoleFinder::ENGINE).to be_frozen.and include('__raider')
  end
end
