# frozen_string_literal: true

require 'securerandom'
require 'timeout'
require_relative '../helper'
require_relative '../fixtures/acme/orders/v1/charge_pb'

module ProtobufIntegrationHelpers
  NATS_URL = ENV.fetch('LEOPARD_NATS_URL', 'nats://127.0.0.1:4222')
  ServerMiddleware = Rubyists::Leopard::Protobuf::ServerMiddleware
  ClientMiddleware = Rubyists::Leopard::Protobuf::ClientMiddleware

  private

  def setup_nats_context
    @workers = []
    @clients = []
    @streams = []
    @buckets = []
    @klasses = []
    skip 'NATS JetStream broker not available' unless jetstream_available?

    @admin = NATS.connect(uri: NATS_URL, reconnect: false, connect_timeout: 0.5, max_reconnect_attempts: 0)
    @js = @admin.jetstream
  end

  def teardown_nats_context
    @clients.reverse_each(&:close)
    @workers.reverse_each(&:stop)
    cleanup_broker
    @klasses.reverse_each { |k| remove_const_safely(k) }
    @admin&.close
  end

  def jetstream_available?
    nc = NATS.connect(uri: NATS_URL, reconnect: false, connect_timeout: 0.5, max_reconnect_attempts: 0)
    nc.jetstream.account_info
    nc.close
    true
  rescue StandardError
    false
  end

  def build_names
    tok = SecureRandom.hex(4)
    {
      stream: "PB_#{tok}", subject: "acme.orders.#{tok}", durable: "pb_cons_#{tok}",
      idem_bucket: "pb_idem_#{tok}", reply_bucket: "pb_rep_#{tok}", service: "PbSvc#{tok}"
    }
  end

  def new_proto_client(schemas: {})
    client = Rubyists::Leopard::Client.new(nats_url: NATS_URL, logger: SemanticLogger[:PbIntegration]) do |cfg|
      cfg.use ClientMiddleware, schemas:
    end
    @clients << client
    client
  end

  def build_service_class(names)
    klass = Class.new { include Rubyists::Leopard::NatsApiServer }
    klass.config.logger = SemanticLogger[:PbIntegration]
    self.class.const_set(names[:service], klass)
    @klasses << klass
    klass
  end

  def boot_worker(klass, names)
    worker = klass.new
    worker.setup_worker(nats_url: NATS_URL, service_opts: { name: names[:service], version: '1.0.0' })
    @workers << worker
  end

  def wait_for_consumer(names)
    Timeout.timeout(5) do
      loop do
        @js.consumer_info(names[:stream], names[:durable])
        return
      rescue NATS::JetStream::Error::NotFound
        sleep 0.05
      end
    end
  end

  def cleanup_broker
    return unless @js

    @buckets.reverse_each { |b| delete_kv_safely(b) }
    @streams.reverse_each { |s| @js.delete_stream(s) }
  end

  def delete_kv_safely(bucket)
    @js.delete_key_value(bucket)
  rescue NATS::JetStream::Error::NotFound
    nil
  end

  def remove_const_safely(klass)
    self.class.send(:remove_const, klass.name.split('::').last)
  rescue NameError
    nil
  end
end

module ProtobufWorkerHelpers
  NATS_URL = ProtobufIntegrationHelpers::NATS_URL
  ServerMiddleware = ProtobufIntegrationHelpers::ServerMiddleware
  ClientMiddleware = ProtobufIntegrationHelpers::ClientMiddleware

  private

  def start_proto_service_api_worker(names, schemas: {})
    klass = build_service_class(names)
    klass.use ServerMiddleware, schemas: schemas.dup
    klass.endpoint(:charge, subject: names[:subject], &charge_response_handler)
    boot_worker(klass, names)
  end

  def start_proto_js_worker(names, klass)
    @js.add_stream(name: names[:stream], subjects: [names[:subject]])
    @streams << names[:stream]
    @buckets.push(names[:idem_bucket], names[:reply_bucket])
    boot_worker(klass, names)
    wait_for_consumer(names)
  end

  def build_idempotent_proto_class(names, executions)
    klass = build_service_class(names)
    klass.transport :jetstream, fetch_timeout: 0.25
    klass.use ServerMiddleware, schemas: { names[:subject] => { response: Acme::Orders::V1::ChargeResponse } }
    klass.use Rubyists::Leopard::IdempotencyMiddleware, bucket: names[:idem_bucket], ttl: 60, key: ->(m) { m.data.order_id }
    klass.endpoint(:charge, subject: names[:subject], durable: names[:durable], &charge_response_handler(executions))
    klass
  end

  def build_header_idempotent_proto_class(names, executions, warnings)
    klass = build_service_class(names)
    klass.config.logger = deprecation_spy_logger(warnings)
    klass.transport :jetstream, fetch_timeout: 0.25
    klass.use Rubyists::Leopard::IdempotencyMiddleware,
      bucket: names[:idem_bucket], ttl: 60, key: ->(m) { m.headers['Idempotency-Key'] }
    klass.use ServerMiddleware
    klass.endpoint(:charge, subject: names[:subject], durable: names[:durable], &charge_response_handler(executions))
    klass
  end

  def deprecation_spy_logger(warnings)
    base = SemanticLogger[:PbIntegration]
    Struct.new(:base, :warnings) do
      def warn(msg = nil, ...)
        warnings << msg if msg.to_s.include?('DEPRECATION')
        base.warn(msg, ...)
      end

      def method_missing(name, ...) = base.public_send(name, ...)
      def respond_to_missing?(name, include_private = false) = base.respond_to?(name, include_private)
    end.new(base, warnings)
  end

  def charge_response_handler(executions = nil)
    lambda do |msg|
      executions&.push(msg.data.order_id)
      Dry::Monads::Success(Acme::Orders::V1::ChargeResponse.new(charged: msg.data.amount_cents, approved: true))
    end
  end

  def call_same_order_twice(names)
    req = Acme::Orders::V1::ChargeRequest.new(order_id: 'ord-js', amount_cents: 7500)
    Array.new(2) { new_proto_client.call(names[:subject], req, reply: { bucket: names[:reply_bucket], ttl: 60 }).value! }
  end

  def run_header_idempotency_scenario(names, executions, warnings)
    start_proto_js_worker(names, build_header_idempotent_proto_class(names, executions, warnings))
    req = Acme::Orders::V1::ChargeRequest.new(order_id: 'ord-hdr', amount_cents: 8800)
    client = new_spy_proto_client(warnings)
    opts = { headers: { 'Idempotency-Key' => 'idem-1' }, reply: { bucket: names[:reply_bucket], ttl: 60 } }
    r1 = client.call(names[:subject], req, msg_id: 'msg-1', **opts).value!
    r2 = client.call(names[:subject], req, msg_id: 'msg-2', **opts).value!
    [r1, r2, client.fetch_reply(names[:subject], 'msg-1', bucket: names[:reply_bucket]).value!]
  end

  def new_spy_proto_client(warnings)
    client = Rubyists::Leopard::Client.new(nats_url: NATS_URL, logger: deprecation_spy_logger(warnings)) do |cfg|
      cfg.use ClientMiddleware
    end
    @clients << client
    client
  end
end

class ProtobufIntegrationTest < Minitest::Test
  include ProtobufIntegrationHelpers
  include ProtobufWorkerHelpers

  def setup = setup_nats_context
  def teardown = teardown_nats_context

  def test_service_api_protobuf_round_trip_via_header_discovery
    names = build_names
    start_proto_service_api_worker(names)
    req = Acme::Orders::V1::ChargeRequest.new(order_id: 'ord-srv', amount_cents: 4200)

    res = new_proto_client.call(names[:subject], req).value!

    assert_instance_of Acme::Orders::V1::ChargeResponse, res.data
    assert_equal [4200, true, :service_api], [res.data.charged, res.data.approved, res.transport]
  end

  def test_subject_map_fallback_interop_without_proto_type_header
    names = build_names
    schemas = { names[:subject] => { request: Acme::Orders::V1::ChargeRequest, response: Acme::Orders::V1::ChargeResponse } }
    start_proto_service_api_worker(names, schemas:)
    raw_bytes = Acme::Orders::V1::ChargeRequest.encode(Acme::Orders::V1::ChargeRequest.new(order_id: 'go-1', amount_cents: 3300))

    reply = @admin.request(names[:subject], raw_bytes, header: { 'Content-Type' => 'application/x-protobuf' }, timeout: 2)
    decoded = Acme::Orders::V1::ChargeResponse.decode(reply.data)

    assert_equal [3300, true], [decoded.charged, decoded.approved]
  end

  def test_jetstream_durable_kv_reply_and_idempotency_replay_with_protobuf
    executions = Queue.new
    names = build_names
    start_proto_js_worker(names, build_idempotent_proto_class(names, executions))
    r1, r2 = call_same_order_twice(names)

    assert_equal [7500, 7500, true], [r1.data.charged, r2.data.charged, r2.data.approved]
    assert_equal 'ord-js', Timeout.timeout(3) { executions.pop }
    assert_empty executions
  end

  def test_jetstream_header_keyed_idempotency_and_fetch_reply_without_deprecation_warnings
    Rubyists::Leopard::JsonMiddleware.reset_deprecation_warnings!
    executions = Queue.new
    warnings = []
    results = run_header_idempotency_scenario(build_names, executions, warnings)

    assert_equal([8800, 8800, 8800], results.map { |r| r.data.charged })
    assert_equal ['ord-hdr', true, []], [Timeout.timeout(3) { executions.pop }, executions.empty?, warnings]
  end
end
