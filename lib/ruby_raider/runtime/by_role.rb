# frozen_string_literal: true

module Raider
  # The WAI-ARIA 1.2 concrete roles, plus generic.
  ROLES = %w[
    alert alertdialog application article banner blockquote button caption cell checkbox code columnheader
    combobox complementary contentinfo definition deletion dialog directory document emphasis feed figure form
    generic grid gridcell group heading img insertion link list listbox listitem log main marquee math menu
    menubar menuitem menuitemcheckbox menuitemradio meter navigation none note option paragraph presentation
    progressbar radio radiogroup region row rowgroup rowheader scrollbar search searchbox separator slider
    spinbutton status strong subscript superscript switch tab table tablist tabpanel term textbox time timer
    toolbar tooltip tree treegrid treeitem
  ].freeze

  # Builds and reads the role locator: a Hash the finders turn into a raider role query.
  module RoleLocator
    OPTIONS = %i[name exact include_hidden level has_text has nth].freeze

    module_function

    def build(role, exact: false, include_hidden: false, **filters)
      given = { **filters, exact: (true if exact), include_hidden: (true if include_hidden) }
      options = OPTIONS.to_h { |key| [key, given[key]] }.compact
      wanted = validated(role, options)
      { role: options.empty? ? [wanted] : [wanted, options] }
    end

    # The value of a :role locator as [role or list of roles, symbol-keyed options].
    def read(value)
      role, options = value.is_a?(Array) ? value : [value, nil]
      raise ArgumentError, 'role: needs a role name and an optional options Hash; use by_role for a list of roles' unless options.nil? || options.is_a?(Hash)

      options = (options || {}).transform_keys(&:to_sym)
      unknown = options.keys - OPTIONS
      raise ArgumentError, "role: unknown option #{unknown.join(', ')}; use #{OPTIONS.join(', ')}" if unknown.any?

      [validated(role, options), options]
    end

    def validated(role, options)
      wanted = role.is_a?(Array) ? validated_list(role) : validated_role(role)
      validated_name(options[:name])
      validated_level(wanted, options[:level])
      validated_text(options[:has_text])
      validated_has(options[:has])
      validated_nth(options[:nth])
      wanted
    end

    def validated_list(roles)
      raise ArgumentError, 'role: the list of roles is empty' if roles.empty?

      roles.map { |role| validated_role(role) }
    end

    def validated_role(role)
      raise ArgumentError, "role: needs a role name, got #{role.inspect}" unless role.is_a?(String) || role.is_a?(Symbol)

      token = role.to_s
      return token if ROLES.include?(token)

      raise ArgumentError, "unknown role '#{token}'; roles are the ARIA role names such as button, link, textbox"
    end

    def validated_name(name)
      raise ArgumentError, "role: name must be a String, got #{name.class}" unless name.nil? || name.is_a?(String)
    end

    # level: filters headings by h1-h6 or aria-level; nil means any level.
    def validated_level(wanted, level)
      return if level.nil?

      other = [*wanted].find { |token| token != 'heading' }
      raise ArgumentError, "level: only applies to the heading role, not '#{other}'" if other
      return if level.is_a?(Integer) && level.between?(1, 6)

      raise ArgumentError, "level: must be an Integer from 1 to 6, got #{level.inspect}"
    end

    def validated_text(text)
      return if text.nil? || (text.is_a?(String) && !text.strip.empty?)

      raise ArgumentError, "has_text: must be a non-empty String, got #{text.inspect}"
    end

    # has: another by_role(...) or { css: '...' }. nth: inside it would read as "contains the second one".
    def validated_has(locator)
      return if locator.nil?

      key, value = locator_pair(locator)
      return if key == 'css' && value.is_a?(String) && !value.strip.empty?
      raise ArgumentError, "has: must be by_role(...) or { css: '...' }, got #{locator.inspect}" unless key == 'role'
      raise ArgumentError, 'has: does not take nth: inside it' if read(value).last.key?(:nth)
    end

    def locator_pair(locator)
      key, value = locator.first if locator.is_a?(Hash) && locator.size == 1
      [key.to_s, value]
    end

    def validated_nth(index)
      return if index.nil? || index.is_a?(Integer)

      raise ArgumentError, "nth: must be an Integer (0 is the first, -1 the last), got #{index.inspect}"
    end
  end

  # role: an ARIA role, or a list of roles that all count. has_text:, has: and nth: narrow the matches.
  def self.by_role(role, name: nil, exact: false, include_hidden: false, level: nil, has_text: nil, has: nil, nth: nil)
    RoleLocator.build(role, name: name, exact: exact, include_hidden: include_hidden, level: level,
                            has_text: has_text, has: has, nth: nth)
  end

  # Locator helpers for page objects and wait helpers.
  module Helpers
    def by_role(role, **options)
      Raider.by_role(role, **options)
    end
  end
end
