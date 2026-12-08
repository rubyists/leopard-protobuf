# frozen_string_literal: true

require 'dry/monads'
require_relative 'registry'

module Rubyists
  module Leopard
    module Protobuf
      # Rack-style Leopard server middleware that decodes inbound Protobuf requests into typed
      # messages on `wrapper.data` and encodes outbound `Success` Protobuf responses to binary wire bytes.
      class ServerMiddleware
        include Dry::Monads[:result]

        # Builds a Protobuf server middleware instance.
        #
        # @param app [#call] Next middleware or handler in the Leopard server chain.
        # @param registry [Registry, nil] Optional pre-built {Registry} instance.
        # @param pool [Google::Protobuf::DescriptorPool, nil] Optional descriptor pool override.
        # @param schemas [Hash, #call] Optional subject fallback map or callable.
        # @param loader [#call, nil] Optional lazy schema-file loader.
        # @param strict [Boolean] Reject non-Protobuf requests with `Failure(code: '400')` when `true`.
        #
        # @return [void]
        def initialize(app, registry: nil, pool: nil, schemas: {}, loader: nil, strict: false) # rubocop:disable Metrics/ParameterLists
          @app = app
          @registry = registry || Registry.new(
            pool: pool || Google::Protobuf::DescriptorPool.generated_pool, schemas:, loader:,
          )
          @strict = strict
        end

        # Decodes an inbound Protobuf request, invokes downstream middleware/handler, and encodes Protobuf replies.
        #
        # @param wrapper [Rubyists::Leopard::MessageWrapper] Wrapped inbound NATS message.
        #
        # @return [Dry::Monads::Result]
        def call(wrapper)
          subject = extract_subject(wrapper)
          decode_error = decode_inbound!(wrapper, subject)
          return decode_error if decode_error

          encode_outbound(wrapper, subject, @app.call(wrapper))
        end

        private

        # Decodes `wrapper.raw.data` onto `wrapper.data` when the request carries Protobuf headers or matches a schema.
        #
        # @param wrapper [Rubyists::Leopard::MessageWrapper] Wrapped inbound message.
        # @param subject [String, nil] Message subject.
        #
        # @return [Dry::Monads::Failure, nil] Failure result on decode/type error, or `nil` on success/passthrough.
        def decode_inbound!(wrapper, subject)
          proto_header = @registry.protobuf_content_type?(wrapper.headers)
          req_class = @registry.resolve(subject:, direction: :request, headers: wrapper.headers)
          return nil unless proto_header || req_class || @strict
          return Failure(code: '400', error: "Unknown Protobuf request type for #{subject}") unless req_class

          wrapper.data = @registry.decode(wrapper.raw.data, req_class)
          nil
        rescue Google::Protobuf::ParseError => e
          Failure(code: '400', error: "Invalid Protobuf payload: #{e.message}")
        end

        # Encodes `Success` Protobuf (or schema-mapped Hash) payloads to binary bytes and stamps wire headers.
        #
        # @param wrapper [Rubyists::Leopard::MessageWrapper] Wrapped message.
        # @param subject [String, nil] Message subject.
        # @param result [Dry::Monads::Result] Downstream result.
        #
        # @return [Dry::Monads::Result]
        def encode_outbound(wrapper, subject, result)
          return result unless result.is_a?(Dry::Monads::Success)

          schema = @registry.resolve(subject:, direction: :response)
          encoded = @registry.encode(result.value!, schema:)
          return result unless encoded

          bytes, type_name = encoded
          wrapper.headers[Registry::CONTENT_TYPE_HEADER] = Registry::CONTENT_TYPE
          wrapper.headers[Registry::TYPE_HEADER] = type_name
          Success(bytes)
        end

        # Extracts the NATS subject from `wrapper.raw` when available.
        #
        # @param wrapper [Rubyists::Leopard::MessageWrapper] Wrapped message.
        #
        # @return [String, nil]
        def extract_subject(wrapper) = wrapper.raw.respond_to?(:subject) ? wrapper.raw.subject : nil
      end
    end
  end
end
