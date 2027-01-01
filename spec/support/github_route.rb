# frozen_string_literal: true

require 'net/http'

# While RAIDER_TEST_GITHUB_PORT is set, what would go to GitHub goes to a server on this computer instead,
# and every other host is refused, so a test can't reach the internet by accident.
# A test process requires it, and a real `raider` command gets it with `ruby -r`.
module GitHubRoute
  HOSTS = %w[api.github.com github.com].freeze
  LOCAL = %w[127.0.0.1 localhost ::1].freeze

  def new(address, port = nil, *)
    local = ENV.fetch('RAIDER_TEST_GITHUB_PORT', nil)
    return super unless local
    return plain_http(super('127.0.0.1', local.to_i, *)) if HOSTS.include?(address)
    raise "A test tried to reach #{address}" unless LOCAL.include?(address)

    super
  end

  private

  # The local server speaks plain HTTP. A caller still has to ask for HTTPS, as GitHub needs it
  def plain_http(http)
    secure = false
    http.define_singleton_method(:use_ssl=) { |value| secure = value }
    http.define_singleton_method(:start) do |&block|
      raise 'GitHub was asked for without HTTPS' unless secure

      super(&block)
    end
    http
  end
end

Net::HTTP.singleton_class.prepend(GitHubRoute)
