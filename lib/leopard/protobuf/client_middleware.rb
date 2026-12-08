# frozen_string_literal: true

require 'dry/monads'
require_relative 'registry'

module Rubyists
  module Leopard
    module Protobuf
      # Rack-style Leopard client middleware that encodes outbound Protobuf requests to binary wire bytes
      # and decodes inbound Protobuf replies (Service API or durable JetStream KV) into typed messages.
      class ClientMiddleware
        include Dry::Monads[:result]

        # Builds a Protobuf client middleware instance.
        #
        # @param app [#call] Next middleware or dispatcher in the Leopard client chain.
        # @param registry [Registry, nil] Optional pre-built {Registry} instance.
        # @param pool [Google::Protobuf::DescriptorPool, nil] Optional descriptor pool override.
        # @param schemas [Hash, #call] Optional subject fallback map or callable.
        # @param loader [#call, nil] Optional lazy schema-file loader.
        #
        # @return [void]
        def initialize(app, registry: nil, pool: nil, schemas: {}, loader: nil)
          @app = app
          @registry = registry || Registry.new(
            pool: pool || Google::Protobuf::DescriptorPool.generated_pool, schemas:, loader:,
          )
        end

        # Encodes outbound Protobuf payloads and decodes inbound Protobuf responses.
        #
        # @param request [Rubyists::Leopard::Client::Request] Outbound Leopard client request.
        #
        # @return [Dry::Monads::Result]
        def call(request)
          encode_outbound!(request)
          decode_inbound(request, @app.call(request))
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
          request.headers[Registry::CONTENT_TYPE_HEADER] = Registry::CONTENT_TYPE
          request.headers[Registry::TYPE_HEADER] = type_name
        end

        # Decodes inbound binary Protobuf response payloads into typed message instances.
        #
        # @param request [Rubyists::Leopard::Client::Request] Outbound request.
        # @param result [Dry::Monads::Result] Downstream transport result.
        #
        # @return [Dry::Monads::Result]
        def decode_inbound(request, result)
          return result unless result.is_a?(Dry::Monads::Success)

          response = result.value!
          return result unless response.data.is_a?(String)

          res_class = resolve_response_class(request, response)
          return result unless res_class

          Success(response.with(data: @registry.decode(response.data, res_class)))
        end

        # Resolves the response message class from response headers first, falling back to subject schemas.
        #
        # @param request [Rubyists::Leopard::Client::Request] Outbound request.
        # @param response [Rubyists::Leopard::Client::Response] Inbound response.
        #
        # @return [Class, nil]
        def resolve_response_class(request, response)
          return nil unless @registry.protobuf_content_type?(response.headers) ||
                            @registry.resolve(subject: request.subject, direction: :response)

          @registry.resolve(subject: request.subject, direction: :response, headers: response.headers)
        end
      end
    end
  end
end
