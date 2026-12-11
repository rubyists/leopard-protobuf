# frozen_string_literal: true

require 'leopard/codec_middleware'
require_relative 'registry'

module Rubyists
  module Leopard
    module Protobuf
      # Rack-style Leopard server codec middleware that decodes inbound Protobuf requests into typed
      # messages on `wrapper.data` and encodes outbound `Success` Protobuf responses to binary wire bytes.
      class ServerMiddleware < Rubyists::Leopard::CodecMiddleware
        # Declares the Protobuf type header as a safe response header owned by this codec.
        #
        # @return [Array<String>]
        def self.response_headers = [Registry::TYPE_HEADER].freeze

        # Builds a Protobuf server middleware instance.
        #
        # @param app [#call] Next middleware or handler in the Leopard server chain.
        # @param options [Hash] Configuration options (`:registry`, `:pool`, `:schemas`, `:loader`, `:strict`).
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
          @strict = @options.fetch(:strict, false)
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

        # Decodes `wrapper.data` when the request carries Protobuf headers or matches a configured subject schema.
        #
        # @param wrapper [Rubyists::Leopard::MessageWrapper] Wrapped inbound message.
        # @param subject [String, nil] Message subject.
        #
        # @return [Dry::Monads::Failure, nil] Terminal 400 rejection on decode/type error, or `nil` on success/passthrough.
        def decode_inbound!(wrapper, subject)
          req_class = @registry.resolve(subject:, direction: :request, headers: wrapper.headers)
          return nil unless protobuf_request?(wrapper, req_class)
          return reject("Unknown Protobuf request type for #{subject}") unless req_class

          decode_payload!(wrapper, req_class)
        rescue Google::Protobuf::ParseError => e
          reject("Invalid Protobuf payload: #{e.message}")
        end

        # Reports whether this middleware should handle decoding for `wrapper`.
        #
        # @param wrapper [Rubyists::Leopard::MessageWrapper] Wrapped inbound message.
        # @param req_class [Class, nil] Resolved request Protobuf class.
        #
        # @return [Boolean]
        def protobuf_request?(wrapper, req_class)
          content_type(wrapper).to_s.downcase.include?('protobuf') || !req_class.nil? || @strict
        end

        # Decodes `wrapper.data` onto `wrapper` when it still holds raw wire bytes (or `nil`).
        #
        # @param wrapper [Rubyists::Leopard::MessageWrapper] Wrapped inbound message.
        # @param req_class [Class] Target Protobuf message class.
        #
        # @return [nil]
        def decode_payload!(wrapper, req_class)
          wrapper.data = @registry.decode(wrapper.data, req_class) if wrapper.data.nil? || wrapper.data.is_a?(String)
          nil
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
          set_content_type(wrapper, Registry::CONTENT_TYPE)
          set_header(wrapper, Registry::TYPE_HEADER, type_name)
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
