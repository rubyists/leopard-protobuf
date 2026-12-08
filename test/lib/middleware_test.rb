# frozen_string_literal: true

require_relative '../helper'
require_relative '../fixtures/acme/orders/v1/charge_pb'

class ProtobufMiddlewareTest < Minitest::Test
  ServerMiddleware = Rubyists::Leopard::Protobuf::ServerMiddleware
  ClientMiddleware = Rubyists::Leopard::Protobuf::ClientMiddleware
  Registry = Rubyists::Leopard::Protobuf::Registry

  def test_server_middleware_decodes_inbound_and_encodes_outbound_protobuf
    wrapper = build_charge_wrapper('ord-9', 1500)
    result = ServerMiddleware.new(charge_handler).call(wrapper)
    decoded = Acme::Orders::V1::ChargeResponse.decode(result.value!)

    assert_equal [1500, true, 'acme.orders.v1.ChargeResponse'],
      [decoded.charged, decoded.approved, wrapper.headers[Registry::TYPE_HEADER]]
  end

  def test_server_middleware_passes_through_json_unless_strict
    wrapper = build_wrapper('orders.json', '{"id":1}', {})
    pass_mw = ServerMiddleware.new(->(w) { Dry::Monads::Success(w.data) })
    strict_mw = ServerMiddleware.new(->(w) { Dry::Monads::Success(w.data) }, strict: true)

    assert_equal({ 'id' => 1 }, pass_mw.call(wrapper).value!)
    assert_equal '400', strict_mw.call(wrapper).failure[:code]
  end

  def test_server_middleware_returns_400_failure_on_malformed_protobuf
    wrapper = build_wrapper(
      'orders.v1.charge', "\xFF\xFF\xFF\xFF\xFF".b,
      { Registry::CONTENT_TYPE_HEADER => Registry::CONTENT_TYPE, Registry::TYPE_HEADER => 'acme.orders.v1.ChargeRequest' }
    )
    mw = ServerMiddleware.new(->(_) { Dry::Monads::Success(:never) })

    assert_equal '400', mw.call(wrapper).failure[:code]
  end

  def test_client_middleware_encodes_request_and_decodes_response
    req = Rubyists::Leopard::Client::Request.new(
      subject: 'orders.v1.charge', payload: Acme::Orders::V1::ChargeRequest.new(order_id: 'c1', amount_cents: 900),
      headers: {}, transport: :service_api, msg_id: 'm1', timeout: 1
    )
    res_bytes = Acme::Orders::V1::ChargeResponse.encode(Acme::Orders::V1::ChargeResponse.new(charged: 900, approved: true))
    mw = ClientMiddleware.new(build_fake_client_app(res_bytes))

    decoded = mw.call(req).value!.data

    assert_equal [900, true, 'acme.orders.v1.ChargeRequest'],
      [decoded.charged, decoded.approved, req.headers[Registry::TYPE_HEADER]]
  end

  private

  def charge_handler
    ->(w) { Dry::Monads::Success(Acme::Orders::V1::ChargeResponse.new(charged: w.data.amount_cents, approved: true)) }
  end

  def build_charge_wrapper(order_id, amount_cents)
    bytes = Acme::Orders::V1::ChargeRequest.encode(Acme::Orders::V1::ChargeRequest.new(order_id:, amount_cents:))
    headers = { Registry::CONTENT_TYPE_HEADER => Registry::CONTENT_TYPE, Registry::TYPE_HEADER => 'acme.orders.v1.ChargeRequest' }
    build_wrapper('orders.v1.charge', bytes, headers)
  end

  def build_wrapper(subject, data, headers)
    raw = Struct.new(:subject, :data, :header).new(subject, data, headers)
    Rubyists::Leopard::MessageWrapper.new(raw)
  end

  def build_fake_client_app(res_bytes)
    lambda do |request|
      headers = { Registry::CONTENT_TYPE_HEADER => Registry::CONTENT_TYPE, Registry::TYPE_HEADER => 'acme.orders.v1.ChargeResponse' }
      Rubyists::Leopard::Client::Wire.success_response(request, data: res_bytes, headers:, raw: nil)
    end
  end
end
