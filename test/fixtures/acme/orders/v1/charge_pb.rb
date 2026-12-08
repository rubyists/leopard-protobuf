# frozen_string_literal: true

require 'google/protobuf'
require 'google/protobuf/descriptor_pb'
require 'google/protobuf/timestamp_pb'

pool = Google::Protobuf::DescriptorPool.generated_pool
unless pool.lookup('acme.orders.v1.ChargeRequest')
  fdp = Google::Protobuf::FileDescriptorProto.new(
    name: 'acme/orders/v1/charge.proto',
    package: 'acme.orders.v1',
    dependency: ['google/protobuf/timestamp.proto'],
    syntax: 'proto3',
    message_type: [
      Google::Protobuf::DescriptorProto.new(
        name: 'ChargeRequest',
        field: [
          Google::Protobuf::FieldDescriptorProto.new(
            name: 'order_id', number: 1, label: :LABEL_OPTIONAL, type: :TYPE_STRING, json_name: 'orderId',
          ),
          Google::Protobuf::FieldDescriptorProto.new(
            name: 'amount_cents', number: 2, label: :LABEL_OPTIONAL, type: :TYPE_INT64, json_name: 'amountCents',
          ),
        ],
      ),
      Google::Protobuf::DescriptorProto.new(
        name: 'ChargeResponse',
        field: [
          Google::Protobuf::FieldDescriptorProto.new(
            name: 'charged', number: 1, label: :LABEL_OPTIONAL, type: :TYPE_INT64, json_name: 'charged',
          ),
          Google::Protobuf::FieldDescriptorProto.new(
            name: 'approved', number: 2, label: :LABEL_OPTIONAL, type: :TYPE_BOOL, json_name: 'approved',
          ),
          Google::Protobuf::FieldDescriptorProto.new(
            name: 'created_at', number: 3, label: :LABEL_OPTIONAL, type: :TYPE_MESSAGE,
            type_name: '.google.protobuf.Timestamp', json_name: 'createdAt'
          ),
        ],
      ),
    ],
  )
  pool.add_serialized_file(Google::Protobuf::FileDescriptorProto.encode(fdp))
end

module Acme
  module Orders
    module V1
      ChargeRequest = Google::Protobuf::DescriptorPool.generated_pool.lookup('acme.orders.v1.ChargeRequest').msgclass
      ChargeResponse = Google::Protobuf::DescriptorPool.generated_pool.lookup('acme.orders.v1.ChargeResponse').msgclass
    end
  end
end
