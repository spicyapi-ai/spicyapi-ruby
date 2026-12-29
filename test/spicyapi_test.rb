# frozen_string_literal: true

require "json"
require_relative "test_helper"

class SpicyAPIClientTest < Minitest::Test
  FakeResponse = Struct.new(:code, :body, :headers) do
    def [](name)
      headers[name.downcase]
    end
  end

  class FakeHTTP
    attr_accessor :use_ssl, :open_timeout, :read_timeout
    attr_reader :host, :port, :captured

    def initialize(host, port, response, captured)
      @host = host
      @port = port
      @response = response
      @captured = captured
    end

    def start
      yield self
    end

    def request(req)
      @captured[:method] = req.method
      @captured[:target] = req.path
      @captured[:body] = req.body.to_s
      @captured[:headers] = {}
      req.each_header { |k, v| @captured[:headers][k.downcase] = v }
      @captured[:use_ssl] = @use_ssl
      @captured[:read_timeout] = @read_timeout
      @response
    end
  end

  def build_stub(status: 200, headers: {}, body: "{}")
    captured = {}
    downcased = headers.transform_keys(&:downcase)
    response = FakeResponse.new(status.to_s, body, downcased)
    factory = ->(host, port) { FakeHTTP.new(host, port, response, captured) }
    [factory, captured]
  end

  def test_list_models_without_api_key
    body = JSON.generate(
      code: 200,
      msg: "success",
      request_id: "req_cat_1",
      data: {
        locale: "en",
        items: [
          {
            model: "bytedance/seedream-5.5/edit",
            modality: "image",
            callable: true
          }
        ]
      }
    )

    factory, req = build_stub(body: body)
    client = SpicyAPI::Client.new(api_key: nil, http_factory: factory)
    catalog = client.list_models(locale: "en")

    assert_equal true, req[:use_ssl]
    assert_equal "GET", req[:method]
    assert_equal "/console/v1/catalog/models?locale=en", req[:target]
    refute req[:headers].key?("authorization")
    assert_equal "en", catalog["locale"]
    assert_equal 1, catalog["items"].length
    assert_equal "bytedance/seedream-5.5/edit", catalog["items"][0]["model"]
  end

  def test_quote_sends_bearer_token_and_returns_quote
    body = JSON.generate(
      code: 200,
      msg: "success",
      request_id: "req_quote_1",
      data: {
        quoteId: "qt_rb_1",
        model: "bytedance/seedream-5.5/edit",
        estimatedCost: "0.0400",
        maxCharge: "0.0400",
        currency: "USD",
        quantity: "1",
        unit: "image",
        expiresAt: "2026-12-28T05:00:00Z"
      }
    )

    factory, req = build_stub(body: body)
    client = SpicyAPI.new(api_key: "sk-spicy-test", http_factory: factory)
    quote = client.quote(
      model: "bytedance/seedream-5.5/edit",
      input: { prompt: "Minimalist glass carafe in studio light" }
    )

    assert_equal "POST", req[:method]
    assert_equal "/api/v1/jobs/quote", req[:target]
    assert_equal "Bearer sk-spicy-test", req[:headers]["authorization"]
    assert_equal "qt_rb_1", quote["quoteId"]
    assert_equal "0.0400", quote["estimatedCost"]
    assert_equal "USD", quote["currency"]
  end

  def test_create_task_forwards_headers_and_wait_query
    body = JSON.generate(
      code: 200,
      msg: "success",
      request_id: "req_create_1",
      data: {
        taskId: "tsk_rb_9",
        state: "queued",
        estimatedCost: "0.0400",
        deadlineAt: "2026-12-28T05:10:00Z"
      }
    )

    factory, req = build_stub(body: body)
    client = SpicyAPI.new(api_key: "sk-spicy-test", http_factory: factory)
    created = client.create_task(
      model: "bytedance/seedream-5.5/edit",
      input: { prompt: "Timber bridge over calm water" },
      quote_id: "qt_rb_1",
      expected_cost: "0.0400",
      idempotency_key: "idem-rb-1",
      wait_seconds: 45,
      retention_seconds: 600
    )

    assert_equal "POST", req[:method]
    assert_equal "/api/v1/jobs/createTask?wait=45", req[:target]
    assert_equal "idem-rb-1", req[:headers]["idempotency-key"]
    assert_equal "600", req[:headers]["x-spicy-retention"]
    assert_equal 55, req[:read_timeout]
    sent = JSON.parse(req[:body])
    assert_equal "qt_rb_1", sent["quoteId"]
    assert_equal "tsk_rb_9", created["taskId"]
    refute SpicyAPI.terminal_state?(created["state"])
  end

  def test_get_task_returns_record_and_terminal_helper
    body = JSON.generate(
      code: 200,
      msg: "success",
      request_id: "req_rec_1",
      data: {
        taskId: "tsk_rb_9",
        model: "bytedance/seedream-5.5/edit",
        state: "succeeded",
        cost: "0.0400",
        settled: true,
        createdAt: "2026-12-28T05:00:00Z",
        output: {
          assets: [
            { key: "outputs/0.png", url: "https://cdn.spicyapi.ai/signed/0.png", mimeType: "image/png" }
          ]
        }
      }
    )

    factory, req = build_stub(body: body)
    client = SpicyAPI.new(api_key: "sk-spicy-test", http_factory: factory)
    record = client.get_task("tsk_rb_9")

    assert_equal "GET", req[:method]
    assert_equal "/api/v1/jobs/recordInfo?taskId=tsk_rb_9", req[:target]
    assert SpicyAPI.terminal_state?(record["state"])
    assert_equal true, record["settled"]
    assert_equal 1, record["output"]["assets"].length
  end

  def test_chat_completions_parses_response_and_task_header
    body = JSON.generate(
      id: "chatcmpl_rb_1",
      object: "chat.completion",
      model: "deepseek/deepseek-v3/chat",
      choices: [
        {
          index: 0,
          message: { role: "assistant", content: "Hello from Ruby." },
          finish_reason: "stop"
        }
      ],
      usage: { prompt_tokens: 9, completion_tokens: 4, total_tokens: 13 }
    )

    factory, req = build_stub(body: body, headers: { "X-Spicy-Task-Id" => "tsk_chat_rb" })
    client = SpicyAPI.new(api_key: "sk-spicy-test", http_factory: factory)
    chat = client.chat_completions(
      model: "deepseek/deepseek-v3/chat",
      messages: [{ role: "user", content: "Hi" }],
      temperature: 0.3,
      idempotency_key: "chat-rb-1"
    )

    assert_equal "POST", req[:method]
    assert_equal "/v1/chat/completions", req[:target]
    assert_equal "chat-rb-1", req[:headers]["idempotency-key"]
    assert_equal "tsk_chat_rb", chat["spicy_task_id"]
    assert_equal "Hello from Ruby.", chat["choices"][0]["message"]["content"]
  end

  def test_api_error_exposes_status_code_and_request_id
    body = JSON.generate(
      code: 40201,
      msg: "Insufficient balance",
      request_id: "req_err_rb"
    )

    factory, _req = build_stub(status: 402, body: body)
    client = SpicyAPI.new(api_key: "sk-spicy-test", http_factory: factory)
    error = assert_raises(SpicyAPI::APIError) do
      client.quote(model: "example/model", input: {})
    end

    assert_equal 402, error.status
    assert_equal "40201", error.code
    assert_equal "req_err_rb", error.request_id
    assert_includes error.message, "Insufficient balance"
  end

  def test_missing_api_key_raises_configuration_error
    client = SpicyAPI::Client.new(api_key: nil)
    assert_raises(SpicyAPI::ConfigurationError) { client.get_task("tsk_1") }
  end

  def test_unauthorized_response_redacts_diagnostics_and_nested_body
    factory, = build_stub(status: 401, body: JSON.generate(
      code: 40101, msg: "Rejected fixture-key", request_id: "r-fixture-key",
      data: { details: ["Bearer fixture-key"] }
    ))
    client = SpicyAPI.new(api_key: " fixture-key ", http_factory: factory)
    error = assert_raises(SpicyAPI::APIError) { client.get_task("task") }

    assert_equal 401, error.status
    assert_equal "40101", error.code
    assert_includes error.message, "Rejected"
    refute_includes error.message, "fixture-key"
    refute_includes error.body.inspect, "fixture-key"
    refute_includes client.inspect, "fixture-key"
  end

  def test_chat_error_falls_back_to_error_type
    factory, = build_stub(status: 503, body: JSON.generate(
      error: { type: "unavailable", message: "retry later fixture-key" }, request_id: "r-5"
    ))
    client = SpicyAPI.new(api_key: "fixture-key", http_factory: factory)
    error = assert_raises(SpicyAPI::APIError) { client.chat_completions(model: "m", messages: []) }

    assert_equal 503, error.status
    assert_equal "unavailable", error.code
    assert_equal "r-5", error.request_id
    refute_includes error.message, "fixture-key"
  end

  def test_gateway_error_is_safe_even_without_json
    factory, = build_stub(status: 502, body: "Gateway rejected fixture-key")
    client = SpicyAPI.new(api_key: "fixture-key", http_factory: factory)
    error = assert_raises(SpicyAPI::APIError) { client.list_models }

    assert_equal 502, error.status
    assert_nil error.code
    refute_includes error.message, "fixture-key"
    refute_includes error.body, "fixture-key"
  end

  def test_timeout_is_wrapped_without_echoing_credentials
    factory = ->(*) { raise Timeout::Error, "read timeout for fixture-key" }
    client = SpicyAPI.new(api_key: "fixture-key", http_factory: factory)
    error = assert_raises(SpicyAPI::TransportError) { client.get_task("t") }

    assert_includes error.message, "read timeout"
    refute_includes error.full_message, "fixture-key"
    assert_nil error.cause
  end

  def test_price_change_in_http_success_is_an_error
    factory, = build_stub(body: JSON.generate(code: 40901, msg: "Price changed", request_id: "r-2"))
    client = SpicyAPI.new(api_key: "fixture-key", http_factory: factory)
    error = assert_raises(SpicyAPI::APIError) { client.create_task(model: "m", input: {}) }

    assert_equal 200, error.status
    assert_equal "40901", error.code
    assert_equal "r-2", error.request_id
  end

  def test_invalid_cost_and_empty_quote_id_are_rejected_before_http
    client = SpicyAPI.new(api_key: "fixture-key", http_factory: ->(*) { flunk "unexpected HTTP" })
    ["", "1.0\n", "-1", "+1", "NaN", "1e-9", ".5", "1.", "0.0000000001", 1.0, false].each do |bad|
      assert_raises(SpicyAPI::ConfigurationError) do
        client.create_task(model: "m", input: {}, expected_cost: bad)
      end
    end
    assert_raises(SpicyAPI::ConfigurationError) { client.create_task(model: "m", input: {}, quote_id: "  ") }
  end

  def test_nano_usd_and_zero_wait_are_sent_verbatim
    factory, req = build_stub(status: 202, body: JSON.generate(code: 200, data: { taskId: "t" }))
    client = SpicyAPI.new(api_key: "fixture-key", http_factory: factory, read_timeout: 45)
    client.create_task(model: "m", input: {}, quote_id: "q", expected_cost: "0.000000001",
                       wait_seconds: 0, retention_seconds: 0)

    assert_equal "0.000000001", JSON.parse(req[:body])["expectedCost"]
    assert_equal "0", req[:headers]["x-spicy-retention"]
    assert_equal "/api/v1/jobs/createTask?wait=0", req[:target]
    assert_equal 45, req[:read_timeout]
  end

  def test_quote_requires_a_usd_amount_and_currency
    valid = { quoteId: "q", currency: "USD", estimatedCost: "1", maxCharge: "1" }
    { currency: "EUR", quoteId: " ", estimatedCost: 1, maxCharge: "-1", expectedCharge: "NaN" }.each do |k, v|
      factory, = build_stub(body: JSON.generate(code: 200, data: valid.merge(k => v)))
      client = SpicyAPI.new(api_key: "fixture-key", http_factory: factory)
      error = assert_raises(SpicyAPI::APIError) { client.quote(model: "m", input: {}) }
      assert_includes error.message, "USD"
    end
  end

  def test_polling_encodes_id_and_keeps_unknown_state_open
    factory, req = build_stub(body: JSON.generate(code: 200, data: { state: "delayed", note: "fixture-key" }))
    client = SpicyAPI.new(api_key: "fixture-key", base_url: " https://example.test/proxy/// ", http_factory: factory)
    task = client.get_task(" a/b &+? ")

    assert_equal "/proxy/api/v1/jobs/recordInfo?taskId=a%2Fb+%26%2B%3F", req[:target]
    assert_equal "fixture-key", task["note"]
    refute SpicyAPI.terminal_state?(task["state"])
    assert SpicyAPI.terminal_state?(:expired)
    assert SpicyAPI.terminal_state?(:canceled)
  end

  def test_ambiguous_base_urls_are_rejected_without_echoing_input
    %w[https://fixture-key@example.test https://example.test/?key=fixture-key https://example.test/#fixture-key].each do |url|
      error = assert_raises(SpicyAPI::ConfigurationError) { SpicyAPI.new(api_key: nil, base_url: url) }
      refute_includes error.message, "fixture-key"
    end
  end
end
