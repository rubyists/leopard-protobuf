# frozen_string_literal: true

require 'leopard/codec_middleware'
require_relative 'registry'

module Rubyists
  module Leopard
    module Protobuf
      # Rack-style Leopard client codec middleware that encodes outbound Protobuf requests to binary wire bytes
      # and decodes inbound Protobuf replies (Service API or durable JetStream KV) into typed messages.
      class ClientMiddleware < Rubyists::Leopard::CodecMiddleware
        # Declares the Protobuf type header as a safe response header owned by this codec.
        #
        # @return [Array<String>]
        def self.response_headers = [Registry::TYPE_HEADER].freeze

        # Builds a Protobuf client middleware instance.
        #
        # @param app [#call] Next middleware or dispatcher in the Leopard client chain.
        # @param options [Hash] Configuration options (`:registry`, `:pool`, `:schemas`, `:loader`).
        # @param kwargs [Hash] Keyword configuration options merged over `options`.
        #
        # @return [void]
        def initialize(app, options = {}, **kwargs)
          super
          @registry = @options[:registry] || Registry.new(
            pool: @options[:pool] || Google::Protobuf::DescriptorPool.generated_pool,
            schemas: @options.fetch(:schemas, {}),
            loader: @options[:loader],
          )
        end

        # Encodes outbound Protobuf payloads and decodes inbound Protobuf responses.
        #
        # @param request [Rubyists::Leopard::Client::Request] Outbound Leopard client request.
        #
        # @return [Dry::Monads::Result]
        def call(request)
          encode_outbound!(request)
          decode_inbound(request.subject, @app.call(request))
        end

        # Decodes a fetched durable reply (`Success(Client::Response)`) without running outbound request encoding.
        #
        # Invoked by `Rubyists::Leopard::Client#fetch_reply` when recovering stored JetStream KV replies.
        #
        # @param result [Dry::Monads::Result] Fetched durable reply result.
        #
        # @return [Dry::Monads::Result]
        def decode_response(result)
          subject = result.success? && result.value!.respond_to?(:subject) ? result.value!.subject : nil
          decode_inbound(subject, result)
        end

        private

        # Encodes `request.payload` to binary bytes and stamps Protobuf wire headers when applicable.
        #
        # @param request [Rubyists::Leopard::Client::Request] Outbound request.
        #
        # @return [void]
        def encode_outbound!(request)
          schema = @registry.resolve(subject: request.subject, direction: :request, headers: request.headers)
          encoded = @registry.encode(request.payload, schema:)
          return unless encoded

          bytes, type_name = encoded
          request.payload = bytes
          set_content_type(request, Registry::CONTENT_TYPE)
          set_header(request, Registry::TYPE_HEADER, type_name)
        end

        # Decodes inbound binary Protobuf response payloads into typed message instances.
        #
        # @param subject [String, nil] Target NATS subject for schema fallback resolution.
        # @param result [Dry::Monads::Result] Downstream transport or fetched reply result.
        #
        # @return [Dry::Monads::Result]
        def decode_inbound(subject, result)
          return result unless result.is_a?(Dry::Monads::Success)

          response = result.value!
          return result unless response.respond_to?(:data) && response.data.is_a?(String)

          res_class = resolve_response_class(subject, response)
          return result unless res_class

          Success(response.with(data: @registry.decode(response.data, res_class)))
        end

        # Resolves the response message class from response headers first, falling back to subject schemas.
        #
        # @param subject [String, nil] Target NATS subject.
        # @param response [Rubyists::Leopard::Client::Response] Inbound response.
        #
        # @return [Class, nil]
        def resolve_response_class(subject, response)
          proto_header = content_type(response).to_s.downcase.include?('protobuf')
          return nil unless proto_header || @registry.resolve(subject:, direction: :response)

          @registry.resolve(subject:, direction: :response, headers: response.headers)
        end
      end
    end
  end
end
