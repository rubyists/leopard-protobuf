# frozen_string_literal: true

require 'google/protobuf'
require 'json'

module Rubyists
  module Leopard
    module Protobuf
      # Resolves Protobuf message classes (header-first via `DescriptorPool`, with subject-map fallback)
      # and encodes/decodes binary Protobuf payloads.
      class Registry
        # Wire header identifying the media type of a Protobuf payload.
        CONTENT_TYPE_HEADER = 'Content-Type'

        # Canonical binary Protobuf content type.
        CONTENT_TYPE = 'application/x-protobuf'

        # Wire header carrying the fully-qualified Protobuf message class (e.g. `acme.orders.v1.ChargeRequest`).
        TYPE_HEADER = 'Leopard-Protobuf-Class'

        # Builds a Protobuf schema registry backed by a `Google::Protobuf::DescriptorPool`.
        #
        # @param pool [Google::Protobuf::DescriptorPool] Descriptor pool (defaults to `generated_pool`).
        # @param schemas [Hash, #call] Optional subject fallback map (`{ 'sub' => { request: Klass, response: Klass } }`)
        #   or callable accepting `(subject, direction)`.
        # @param loader [#call, nil] Optional lazy loader called with `type_name` when `pool.lookup` misses.
        #
        # @return [void]
        def initialize(pool: Google::Protobuf::DescriptorPool.generated_pool, schemas: {}, loader: nil)
          @pool = pool
          @schemas = schemas
          @loader = loader
        end

        # Resolves a Protobuf message class for `subject` and `direction` (`:request` or `:response`).
        #
        # Checks `Leopard-Protobuf-Class` header first via the descriptor pool, then falls back to `schemas`.
        #
        # @param subject [String, Symbol, nil] NATS subject.
        # @param direction [Symbol] `:request` or `:response`.
        # @param headers [Hash] Optional wire headers.
        #
        # @return [Class, nil] Resolved Protobuf message class, or `nil` when unresolved.
        def resolve(subject:, direction:, headers: {})
          type_name = header_value(headers, TYPE_HEADER)
          return lookup_type(type_name) unless type_name.empty?

          resolve_from_schemas(subject, direction)
        end

        # Looks up a Protobuf message class by fully-qualified type name, invoking `loader` once on a miss.
        #
        # @param type_name [String] Fully-qualified Protobuf type name (e.g. `acme.orders.v1.ChargeRequest`).
        #
        # @return [Class, nil]
        def lookup_type(type_name)
          name = type_name.to_s.strip
          return nil if name.empty?

          desc = @pool.lookup(name)
          if desc.nil? && @loader
            @loader.call(name)
            desc = @pool.lookup(name)
          end
          desc&.msgclass
        end

        # Encodes a Protobuf message instance (or a Hash when `schema` is given) into binary bytes.
        #
        # @param payload [Object] Outbound payload (`Google::Protobuf::MessageExts`, `Hash`, or passthrough value).
        # @param schema [Class, nil] Optional Protobuf message class used to coerce Hash payloads.
        #
        # @return [Array(String, String), nil] `[binary_bytes, full_type_name]` or `nil` if not encodable.
        def encode(payload, schema: nil)
          msg = coerce_message(payload, schema)
          return nil unless msg

          [msg.class.encode(msg).b, msg.class.descriptor.name]
        end

        # Decodes binary Protobuf wire bytes into an instance of `msg_class`.
        #
        # @param bytes [String] Raw binary wire payload.
        # @param msg_class [Class] Target Protobuf message class.
        #
        # @return [Google::Protobuf::MessageExts]
        def decode(bytes, msg_class) = msg_class.decode(bytes.to_s.b)

        # Reports whether `headers` declares a Protobuf `Content-Type`.
        #
        # @param headers [Hash] Wire headers.
        #
        # @return [Boolean]
        def protobuf_content_type?(headers) = header_value(headers, CONTENT_TYPE_HEADER).downcase.include?('protobuf')

        # Reads a header value case-insensitively as a stripped string.
        #
        # @param headers [Hash, nil] Wire headers.
        # @param name [String] Header name.
        #
        # @return [String]
        def header_value(headers, name)
          return '' unless headers.is_a?(Hash)

          headers.find { |k, _| k.to_s.casecmp?(name) }&.last.to_s.strip
        end

        private

        # Resolves a Protobuf message class from the configured subject fallback `schemas`.
        #
        # @param subject [String, Symbol, nil] NATS subject.
        # @param direction [Symbol] `:request` or `:response`.
        #
        # @return [Class, nil]
        def resolve_from_schemas(subject, direction)
          return nil if subject.nil?

          candidate = lookup_subject_entry(subject, direction)
          candidate.is_a?(String) ? lookup_type(candidate) : candidate
        end

        # Extracts the raw schema entry for `(subject, direction)` from a Hash or callable.
        #
        # @param subject [String, Symbol] NATS subject.
        # @param direction [Symbol] `:request` or `:response`.
        #
        # @return [Class, String, nil]
        def lookup_subject_entry(subject, direction)
          return @schemas.call(subject.to_s, direction) if @schemas.respond_to?(:call)

          entry = @schemas[subject.to_s] || @schemas[subject.to_sym]
          entry.is_a?(Hash) ? (entry[direction] || entry[direction.to_s]) : entry
        end

        # Coerces a Protobuf message instance or Hash (+ schema) into a Protobuf message instance.
        #
        # Uses `decode_json` for Hash payloads so Proto3 JSON conventions (`int64` strings, nested messages,
        # RFC 3339 timestamps from Ruby `Time`, and enums) round-trip cleanly across JSON stores.
        #
        # @param payload [Object] Candidate payload.
        # @param schema [Class, nil] Target Protobuf message class for Hash payloads.
        #
        # @return [Google::Protobuf::MessageExts, nil]
        def coerce_message(payload, schema)
          return payload if payload.is_a?(Google::Protobuf::MessageExts)
          return schema.decode_json(JSON.generate(normalize_json_value(payload))) if schema && payload.is_a?(Hash)

          nil
        end

        # Recursively normalizes Ruby values (such as `Time` -> RFC 3339 UTC) for Proto3 JSON decoding.
        #
        # @param value [Object] Candidate field value.
        #
        # @return [Object]
        def normalize_json_value(value)
          case value
          when Time then value.utc.strftime('%Y-%m-%dT%H:%M:%S.%9NZ')
          when Google::Protobuf::MessageExts then JSON.parse(value.to_json)
          when Hash then value.transform_values { |v| normalize_json_value(v) }
          when Array then value.map { |v| normalize_json_value(v) }
          else value
          end
        end
      end
    end
  end
end
