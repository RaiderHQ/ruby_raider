# frozen_string_literal: true

require 'json'
require 'socket'
require_relative 'github_route'

# A small web server on this computer that answers the way GitHub's releases do
class LocalGitHub
  API = '/repos/RaiderHQ/raider_desktop/releases/latest'
  # One name for every system the downloader knows, so the test works on any computer
  ASSETS = %w[Raider-Desktop.dmg Raider-Desktop-setup.exe Raider-Desktop.AppImage].freeze
  BODY = ('raider desktop ' * 5_000).freeze
  REASONS = { 200 => 'OK', 302 => 'Found', 404 => 'Not Found', 500 => 'Internal Server Error' }.freeze

  attr_reader :port, :requests

  def self.asset_url(name) = "https://github.com/download/#{name}"

  def initialize
    @server = TCPServer.new('127.0.0.1', 0)
    @port = @server.addr[1]
    @routes = {}
    @requests = []
    Thread.new { serve }
  end

  def on(path, status: 200, body: '', headers: {})
    @routes[path] = [status, headers, body]
  end

  # The latest release, with the files it offers and each of them downloadable
  def release(names = ASSETS, tag: 'v9.8.7')
    assets = names.map { |name| { name:, browser_download_url: self.class.asset_url(name), size: BODY.bytesize } }
    on(API, body: JSON.generate(tag_name: tag, assets:))
    names.each { |name| on("/download/#{name}", body: BODY) }
  end

  def redirect(path, to)
    on(path, status: 302, headers: { 'Location' => "https://github.com#{to}" })
  end

  # Stops listening, so the port refuses connections from then on
  def stop
    @server.close
  end

  private

  def serve
    loop { answer(@server.accept) }
  rescue IOError
    # stop closed the server
  end

  def answer(client)
    path = client.gets.to_s.split[1]
    nil until client.gets.to_s.strip.empty?
    @requests << path
    status, headers, body = @routes.fetch(path, [404, {}, ''])
    head = headers.merge('Content-Length' => body.bytesize, 'Connection' => 'close').map { |k, v| "#{k}: #{v}\r\n" }
    client.write("HTTP/1.1 #{status} #{REASONS.fetch(status)}\r\n#{head.join}\r\n#{body}")
  ensure
    client.close
  end
end
