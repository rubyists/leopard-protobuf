# frozen_string_literal: true

require_relative '../helper'
require_relative '../fixtures/acme/orders/v1/charge_pb'

class RegistryTest < Minitest::Test
  Registry = Rubyists::Leopard::Protobuf::Registry

  def test_resolves_header_first_and_falls_back_to_subject_schemas
    reg = Registry.new(
      schemas: {
        'orders.v1.charge' => { request: Acme::Orders::V1::ChargeRequest, response: Acme::Orders::V1::ChargeResponse },
      },
    )

    from_header = reg.resolve(
      subject: 'other.subject', direction: :request, headers: { Registry::TYPE_HEADER => 'acme.orders.v1.ChargeRequest' },
    )
    from_subject = reg.resolve(subject: 'orders.v1.charge', direction: :response)

    assert_equal [Acme::Orders::V1::ChargeRequest, Acme::Orders::V1::ChargeResponse], [from_header, from_subject]
  end

  def test_invokes_lazy_loader_on_pool_miss
    loaded = []
    pool = Google::Protobuf::DescriptorPool.new
    loader = ->(type_name) { loaded << type_name }
    reg = Registry.new(pool:, loader:)

    assert_nil reg.lookup_type('acme.lazy.v1.Ping')
    assert_equal ['acme.lazy.v1.Ping'], loaded
  end

  def test_encodes_and_decodes_proto_messages_and_hashes
    reg = Registry.new
    msg = Acme::Orders::V1::ChargeRequest.new(order_id: 'ord-1', amount_cents: 2500)
    bytes, type_name = reg.encode(msg)
    from_hash, = reg.encode({ order_id: 'ord-1', amount_cents: 2500 }, schema: Acme::Orders::V1::ChargeRequest)

    assert_equal ['acme.orders.v1.ChargeRequest', bytes], [type_name, from_hash]
    assert_equal msg, reg.decode(bytes, Acme::Orders::V1::ChargeRequest)
  end
end
