# frozen_string_literal: true

require 'openssl'
require 'socket'
require 'tmpdir'

module Raider
  module Spec
    # The internet, on this computer: an HTTPS proxy on 127.0.0.1 that answers for every host itself,
    # with a certificate made for the run. A child process started with #env can reach nothing else.
    # :reek:TooManyInstanceVariables { max_instance_variables: 7 } -- one server: its sockets, certificate and log
    class StandInInternet
      HOSTS = %w[github.com files.example.test].freeze

      # Full urls asked for, in order
      attr_reader :requests

      # routes: { 'https://host/path' => [status, headers, body] }; anything else is a 404
      def initialize(routes = {})
        @routes = routes
        @requests = []
        @dir = Dir.mktmpdir('raider-internet')
        @certificate_file = File.join(@dir, 'ca.pem')
        @context = tls_context
        @server = TCPServer.new('127.0.0.1', 0)
        @thread = Thread.new { serve }
      end

      attr_writer :routes

      def env
        proxy = "http://127.0.0.1:#{@server.addr[1]}"
        { 'http_proxy' => proxy, 'HTTP_PROXY' => nil, 'no_proxy' => '', 'NO_PROXY' => '', 'SSL_CERT_FILE' => @certificate_file }
      end

      def close
        @thread.kill.join
        @server.close
        FileUtils.rm_rf(@dir)
      end

      private

      def serve
        loop do
          socket = @server.accept
          answer(socket)
        rescue IOError, SystemCallError, OpenSSL::SSL::SSLError
          nil # the client hung up, as it does on a body it will not take
        ensure
          socket&.close
        end
      end

      def answer(socket)
        host = read_head(socket).first.split[1].split(':').first
        socket.write("HTTP/1.1 200 Connection established\r\n\r\n")
        tls = OpenSSL::SSL::SSLSocket.new(socket, @context)
        tls.accept
        url = "https://#{host}#{read_head(tls).first.split[1]}"
        @requests << url
        respond(tls, *@routes.fetch(url, [404, {}, '']))
        tls.close
      end

      def respond(tls, status, headers, body)
        all = { 'Content-Length' => body.bytesize, 'Connection' => 'close' }.merge(headers)
        tls.write("HTTP/1.1 #{status} Answer\r\n#{all.map { |key, value| "#{key}: #{value}\r\n" }.join}\r\n", body)
      end

      def read_head(io)
        lines = []
        while (line = io.gets) && line != "\r\n"
          lines << line
        end
        lines
      end

      def tls_context
        key = OpenSSL::PKey::RSA.new(2048)
        certificate = certificate_for(key)
        File.write(@certificate_file, certificate.to_pem)
        OpenSSL::SSL::SSLContext.new.tap { |context| context.add_certificate(certificate, key) }
      end

      def certificate_for(key)
        certificate = OpenSSL::X509::Certificate.new
        certificate.version = 2
        certificate.serial = 1
        certificate.subject = certificate.issuer = OpenSSL::X509::Name.parse('/CN=raider stand-in')
        certificate.public_key = key.public_key
        certificate.not_before = Time.now - 60
        certificate.not_after = Time.now + 3600
        sign(certificate, key)
      end

      def sign(certificate, key)
        factory = OpenSSL::X509::ExtensionFactory.new(certificate, certificate)
        names = HOSTS.map { |host| "DNS:#{host}" }.join(',')
        [['basicConstraints', 'CA:TRUE'], ['subjectAltName', names]].each do |name, value|
          certificate.add_extension(factory.create_extension(name, value))
        end
        certificate.tap { certificate.sign(key, 'SHA256') }
      end
    end
  end
end
