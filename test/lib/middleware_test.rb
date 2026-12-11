# frozen_string_literal: true

require 'stringio'
require 'zlib'
require_relative '../helper'
require_relative '../fixtures/acme/orders/v1/charge_pb'

module ProtobufMiddlewareTestHelpers
  ServerMiddleware = Rubyists::Leopard::Protobuf::ServerMiddleware
  ClientMiddleware = Rubyists::Leopard::Protobuf::ClientMiddleware
  Registry = Rubyists::Leopard::Protobuf::Registry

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

  def gzip_bytes(bytes)
    io = StringIO.new
    gz = Zlib::GzipWriter.new(io)
    gz.write(bytes)
    gz.close
    io.string.b
  end

  def gunzip_bytes(bytes) = Zlib::GzipReader.new(StringIO.new(bytes)).read.b

  def build_gzipped_charge_wrapper(order_id, amount_cents)
    bytes = Acme::Orders::V1::ChargeRequest.encode(Acme::Orders::V1::ChargeRequest.new(order_id:, amount_cents:))
    headers = { Registry::CONTENT_TYPE_HEADER => Registry::CONTENT_TYPE, Registry::TYPE_HEADER => 'acme.orders.v1.ChargeRequest' }
    build_wrapper('orders.v1.charge', gzip_bytes(bytes), headers)
  end

  def build_fetched_reply(subject, res_bytes, headers)
    res = Rubyists::Leopard::Client::Response.new(
      data: res_bytes, headers:, raw: nil, transport: :jetstream, subject:, msg_id: 'fetch-1',
    )
    Dry::Monads::Success(res)
  end

  def encoded_charge_response(charged)
    Acme::Orders::V1::ChargeResponse.encode(Acme::Orders::V1::ChargeResponse.new(charged:, approved: true))
  end
end

class ProtobufMiddlewareTest < Minitest::Test
  include ProtobufMiddlewareTestHelpers

  def test_middlewares_inherit_codec_middleware_and_declare_response_headers
    assert_operator ServerMiddleware, :<, Rubyists::Leopard::CodecMiddleware
    assert_operator ClientMiddleware, :<, Rubyists::Leopard::CodecMiddleware
    assert_equal [true, true, [Registry::TYPE_HEADER], [Registry::TYPE_HEADER]], [
      ServerMiddleware.codec?,
      ClientMiddleware.codec?,
      ServerMiddleware.response_headers,
      ClientMiddleware.response_headers,
    ]
  end

  def test_registered_codecs_suppress_implicit_json_fallback_warnings
    Rubyists::Leopard::JsonMiddleware.reset_deprecation_warnings!
    warnings = []
    logger = Struct.new(:warnings) { def warn(msg) = warnings << msg }.new(warnings)
    server_stack = [[ServerMiddleware, [], {}, nil]]
    client_stack = [[ClientMiddleware, [], {}, nil]]

    assert_equal server_stack, Rubyists::Leopard::JsonMiddleware.resolve_server_stack(server_stack, logger:)
    assert_equal client_stack, Rubyists::Leopard::JsonMiddleware.resolve_client_stack(client_stack, logger:)
    assert_empty warnings
  end

  def test_server_middleware_decodes_inbound_and_encodes_outbound_protobuf
    wrapper = build_charge_wrapper('ord-9', 1500)
    result = ServerMiddleware.new(charge_handler).call(wrapper)
    decoded = Acme::Orders::V1::ChargeResponse.decode(result.value!)
    reply_hdrs = wrapper.respond_to?(:reply_headers) ? wrapper.reply_headers : wrapper.headers

    assert_equal [1500, true, 'acme.orders.v1.ChargeResponse'],
      [decoded.charged, decoded.approved, reply_hdrs[Registry::TYPE_HEADER]]
  end

  def test_server_middleware_decodes_wrapper_data_from_outer_gunzip_middleware
    wrapper = build_gzipped_charge_wrapper('gz-1', 2100)
    proto_mw = ServerMiddleware.new(charge_handler)
    gunzip = lambda do |msg|
      msg.data = gunzip_bytes(msg.data)
      proto_mw.call(msg)
    end
    decoded = Acme::Orders::V1::ChargeResponse.decode(gunzip.call(wrapper).value!)

    assert_equal [2100, true], [decoded.charged, decoded.approved]
  end

  def test_server_middleware_passes_through_non_protobuf_and_coexists_with_json_middleware
    seen = []
    capture = lambda do |w|
      seen << w.data
      Dry::Monads::Success(w.data)
    end
    ServerMiddleware.new(capture).call(build_wrapper('orders.json', '{"id":1}', {}))
    combo = ServerMiddleware.new(Rubyists::Leopard::JsonMiddleware.new(capture))
      .call(build_wrapper('orders.json', '{"id":1}', {})).value!

    assert_equal ['{"id":1}', { 'id' => 1 }, '{"id":1}'], [*seen, combo]
  end

  def test_server_middleware_strict_mode_returns_terminal_400_for_non_protobuf
    strict_mw = ServerMiddleware.new(->(w) { Dry::Monads::Success(w.data) }, strict: true)
    failure = strict_mw.call(build_wrapper('orders.json', '{"id":1}', {})).failure

    assert_equal ['400', true], [failure[:code], failure[:terminal]]
  end

  def test_server_middleware_returns_terminal_400_failure_on_malformed_protobuf
    wrapper = build_wrapper(
      'orders.v1.charge', "\xFF\xFF\xFF\xFF\xFF".b,
      { Registry::CONTENT_TYPE_HEADER => Registry::CONTENT_TYPE, Registry::TYPE_HEADER => 'acme.orders.v1.ChargeRequest' }
    )
    failure = ServerMiddleware.new(->(_) { Dry::Monads::Success(:never) }).call(wrapper).failure

    assert_equal ['400', true], [failure[:code], failure[:terminal]]
    assert_match(/Invalid Protobuf payload/, failure[:description])
  end

  def test_client_middleware_encodes_request_and_decodes_response
    req = Rubyists::Leopard::Client::Request.new(
      subject: 'orders.v1.charge', payload: Acme::Orders::V1::ChargeRequest.new(order_id: 'c1', amount_cents: 900),
      headers: {}, transport: :service_api, msg_id: 'm1', timeout: 1
    )
    mw = ClientMiddleware.new(build_fake_client_app(encoded_charge_response(900)))

    decoded = mw.call(req).value!.data

    assert_equal [900, true, 'acme.orders.v1.ChargeRequest'],
      [decoded.charged, decoded.approved, req.headers[Registry::TYPE_HEADER]]
  end

  def test_client_middleware_decode_response_decodes_fetched_durable_replies
    bytes = encoded_charge_response(6400)
    hdrs = { Registry::CONTENT_TYPE_HEADER => Registry::CONTENT_TYPE, Registry::TYPE_HEADER => 'acme.orders.v1.ChargeResponse' }
    mw = ClientMiddleware.new(
      ->(_) { raise 'should not call app' },
      schemas: { 'orders.v1.charge' => { response: Acme::Orders::V1::ChargeResponse } },
    )
    from_header = mw.decode_response(build_fetched_reply('orders.v1.charge', bytes, hdrs)).value!.data.charged
    from_subject = mw.decode_response(build_fetched_reply('orders.v1.charge', bytes, {})).value!.data.charged

    assert_equal [6400, 6400], [from_header, from_subject]
  end
end
