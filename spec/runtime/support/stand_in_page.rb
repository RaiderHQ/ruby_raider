# frozen_string_literal: true

require_relative 'fake_bridge'

module Raider
  module Spec
    # A page (or phone screen) standing in for the browser behind the real Selenium driver: it holds nodes and
    # answers the commands the runtime sends. A node's value may be a lambda, read again on every command.
    # :reek:TooManyInstanceVariables -- a test double: the page's state
    class StandInPage < FakeBridge
      Node = Struct.new(:id, :locators, :tag, :role, :name, :text, :shown, :enabled, :selected, :attributes,
                        :covering, :shadow, :gone,
                        :readonly)

      attr_accessor :title, :url
      attr_reader :clicked_by_pointer

      def initialize
        super
        @nodes = {}
        @clicked_by_pointer = []
        @role_engine = false
        @title = 'Shop'
        @url = 'https://shop.example.test/basket'
      end

      # locators: what finds the node, written as a test writes them, such as { css: '.row' }
      def add(id, *locators, tag: 'div', **values)
        node = Node.new(id:, locators: locators.map { |locator| wire(*locator.first) }, tag:, text: '', shown: true,
                        enabled: true, selected: false, attributes: {})
        values.each { |key, value| node[key] = value }
        @nodes[id] = node
      end

      def node(id) = @nodes.fetch(id)

      def driver = @driver ||= Raider::Spec.driver(self)

      def commands(name) = calls.count { |call| call.first == name }

      def find_element_by(how, what, ref = [])
        find_elements_by(how, what, ref).first or
          raise Selenium::WebDriver::Error::NoSuchElementError, 'no such element'
      end

      def find_elements_by(how, what, ref = [])
        query = wire(how, what)
        calls << [:find_elements_by, *query, ref]
        @nodes.values.select { |node| node.locators.include?(query) && !now(node.gone) }.map { |node| wrap(node.id) }
      end

      def element_tag_name(ref) = read(ref, :tag)
      def element_text(ref) = read(ref, :text)
      def element_displayed?(ref) = read(ref, :shown)
      def element_enabled?(ref) = read(ref, :enabled)
      def element_selected?(ref) = read(ref, :selected)

      def element_attribute(ref, name)
        now(read(ref, :attributes)[name.to_s])
      end

      def execute_script(script, *args)
        script_calls << [script, *args]
        return role_query(script, *args.drop(1)) if script.include?('window.__raider.role')
        return read(args.first, :shadow) if script == Raider::Actionability::IN_SHADOW

        not_ready(*args)
      end

      def click_element(ref)
        super
        covering = read(ref, :covering)
        raise Selenium::WebDriver::Error::ElementClickInterceptedError, 'click intercepted' if covering
      end

      def action
        Struct.new(:log, :target) do
          def click(element) = tap { self.target = element }
          def perform = log << target.ref.last
        end.new(clicked_by_pointer)
      end

      private

      def wire(how, what, *)
        Selenium::WebDriver::SearchContext.finders.fetch(how.to_sym, how.to_s).then do |by|
          Selenium::WebDriver::Remote::Bridge.locator_converter.convert(by, what)
        end
      end

      def read(ref, key)
        node = node(ref.is_a?(Selenium::WebDriver::Element) ? ref.ref.last : ref)
        raise Selenium::WebDriver::Error::StaleElementReferenceError, 'stale element' if now(node.gone)

        now(node[key])
      end

      def now(value) = value.respond_to?(:call) ? value.call : value

      # What js/actionability.js answers: nil when ready, else the first failing check.
      def not_ready(element, checks)
        id = element.ref.last
        return { 'check' => 'visible' } if checks.include?('visible') && !read(id, :shown)
        return { 'check' => 'enabled' } if checks.include?('enabled') && !read(id, :enabled)
        return { 'check' => 'editable' } if checks.include?('editable') && read(id, :readonly)

        covering = node(id).covering
        { 'check' => 'events', 'covering' => covering } if checks.include?('events') && covering && !node(id).shadow
      end

      # Like the browser, it knows the role engine only after the script that carries it has run.
      def role_query(script, role, options)
        @role_engine ||= script.start_with?(Raider::RoleFinder::ENGINE)
        raise Selenium::WebDriver::Error::JavascriptError, 'Error: __raider not installed' unless @role_engine

        found = @nodes.values.select do |node|
          Array(role).include?(node.role) && (!options['name'] || node.name == options['name'])
        end
        found.map { |node| wrap(node.id) }
      end
    end
  end
end
