# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

module SpicyAPI
  # Zero-dependency HTTP client for [SpicyAPI](https://spicyapi.ai) backed by Ruby's `Net::HTTP`.
  #
  # Covers public model catalog lookup, USD task quoting, asynchronous generation task submission,
  # task status inspection, and OpenAI-compatible chat completions.
  #
  # @see https://spicyapi.ai
  # @see https://spicyapi.ai/docs
  class Client
    # Default SpicyAPI production origin.
    DEFAULT_BASE_URL = "https://api.spicyapi.ai"

    # Default HTTP User-Agent header value.
    USER_AGENT = "spicyapi-ruby/#{SpicyAPI::VERSION}".freeze

    # @return [String] Normalized base URL without a trailing slash.
    attr_reader :base_url

    # @return [Integer, Float] Connection timeout in seconds.
    attr_reader :open_timeout

    # @return [Integer, Float] Socket read timeout in seconds.
    attr_reader :read_timeout

    # Initializes a new SpicyAPI client.
    #
    # @param api_key [String, nil] Bearer API key (`sk-spicy-...`); defaults to `ENV["SPICY_API_KEY"]`.
    # @param base_url [String] Base API origin; defaults to {DEFAULT_BASE_URL}.
    # @param open_timeout [Integer, Float] Connection timeout in seconds.
    # @param read_timeout [Integer, Float] Response read timeout in seconds.
    # @param http_factory [#call, nil] Optional factory `(host, port) -> Net::HTTP`-compatible object.
    # @raise [SpicyAPI::ConfigurationError] when `base_url` is not a valid HTTP(S) URL.
    def initialize(
      api_key: ENV["SPICY_API_KEY"],
      base_url: DEFAULT_BASE_URL,
      open_timeout: 10,
      read_timeout: 30,
      http_factory: nil
    )
      @api_key = normalize_optional(api_key)
      @base_url = normalize_base_url(base_url)
      @open_timeout = open_timeout
      @read_timeout = read_timeout
      @http_factory = http_factory || ->(host, port) { Net::HTTP.new(host, port) }
    end

    # Diagnostic output excludes the API key and the transport.
    def inspect
      "#<#{self.class} base_url=#{@base_url.inspect}>"
    end

    # Fetches the public model catalog from `GET /console/v1/catalog/models`.
    #
    # This route is publicly readable and does not require an API key.
    #
    # @param locale [String, nil] Optional locale code such as `"en"` or `"ja"`.
    # @return [Hash] Parsed catalog data containing `"locale"` and `"items"`.
    # @raise [SpicyAPI::APIError] on API or HTTP errors.
    # @raise [SpicyAPI::TransportError] on network failures.
    def list_models(locale: nil)
      query = {}
      normalized_locale = normalize_optional(locale)
      query["locale"] = normalized_locale if normalized_locale

      response = perform_request(:get, "/console/v1/catalog/models", query: query, auth_required: false)
      parse_envelope(response)
    end

    # Requests an upfront USD price quote via `POST /api/v1/jobs/quote`.
    #
    # @param model [String] Canonical SpicyAPI model identifier.
    # @param input [Hash] Model-specific input parameters.
    # @param callback_url [String, nil] Optional HTTPS webhook callback URL.
    # @return [Hash] Quote fields (`quoteId`, `estimatedCost`, `maxCharge`, `currency`, `expiresAt`).
    # @raise [SpicyAPI::ConfigurationError] if no API key is configured.
    # @raise [SpicyAPI::APIError] on API errors.
    def quote(model:, input:, callback_url: nil)
      payload = { "model" => model, "input" => input }
      payload["callBackUrl"] = callback_url if callback_url

      response = perform_request(:post, "/api/v1/jobs/quote", body: payload, auth_required: true)
      data = parse_envelope(response)
      unless data.is_a?(Hash) && data["currency"] == "USD" && data["quoteId"].is_a?(String) &&
             !data["quoteId"].strip.empty? && valid_usd?(data["estimatedCost"]) && valid_usd?(data["maxCharge"]) &&
             (data["expectedCharge"].nil? || valid_usd?(data["expectedCharge"]))
        raise api_error("Expected a valid USD quote", status: response.code.to_i)
      end
      data
    end

    # Submits an asynchronous generation task via `POST /api/v1/jobs/createTask`.
    #
    # @param model [String] Canonical SpicyAPI model identifier.
    # @param input [Hash] Model-specific input parameters.
    # @param callback_url [String, nil] Optional HTTPS webhook callback URL.
    # @param quote_id [String, nil] Optional `quoteId` returned by {#quote}.
    # @param expected_cost [String, nil] Optional USD decimal cost matching `quote_id`.
    # @param idempotency_key [String, nil] Optional `Idempotency-Key` header for safe retries.
    # @param wait_seconds [Integer, nil] Optional server-side long-poll duration (`?wait=N`).
    # @param retention_seconds [Integer, nil] Optional retention cap in seconds (`X-Spicy-Retention`).
    # @return [Hash] Acceptance record containing `taskId`, `state`, `estimatedCost`, and `deadlineAt`.
    # @raise [SpicyAPI::ConfigurationError] on missing API key or invalid negative arguments.
    # @raise [SpicyAPI::APIError] on API errors.
    def create_task(
      model:,
      input:,
      callback_url: nil,
      quote_id: nil,
      expected_cost: nil,
      idempotency_key: nil,
      wait_seconds: nil,
      retention_seconds: nil
    )
      unless expected_cost.nil? || valid_usd?(expected_cost)
        raise ConfigurationError, "expected_cost must be a non-negative USD decimal string with at most nine fractional digits"
      end
      unless quote_id.nil? || (quote_id.is_a?(String) && !quote_id.strip.empty?)
        raise ConfigurationError, "quote_id must be a non-empty string"
      end
      validate_non_negative!("wait_seconds", wait_seconds)
      validate_non_negative!("retention_seconds", retention_seconds)

      payload = { "model" => model, "input" => input }
      payload["callBackUrl"] = callback_url if callback_url
      payload["quoteId"] = quote_id if quote_id
      payload["expectedCost"] = expected_cost if expected_cost

      query = {}
      query["wait"] = wait_seconds.to_s unless wait_seconds.nil?

      headers = {}
      idem = normalize_optional(idempotency_key)
      headers["Idempotency-Key"] = idem if idem
      headers["X-Spicy-Retention"] = retention_seconds.to_s unless retention_seconds.nil?

      effective_read_timeout = @read_timeout
      if wait_seconds && (wait_seconds + 10) > effective_read_timeout
        effective_read_timeout = wait_seconds + 10
      end

      response = perform_request(
        :post,
        "/api/v1/jobs/createTask",
        query: query,
        headers: headers,
        body: payload,
        auth_required: true,
        read_timeout: effective_read_timeout
      )
      parse_envelope(response)
    end

    # Fetches task state, billing settlement, and outputs via `GET /api/v1/jobs/recordInfo`.
    #
    # @param task_id [String] Task identifier returned by {#create_task}.
    # @return [Hash] Full task record including `state`, `cost`, `settled`, and `output`.
    # @raise [SpicyAPI::ConfigurationError] when `task_id` or API key is missing.
    # @raise [SpicyAPI::APIError] on API errors.
    def get_task(task_id)
      id = normalize_optional(task_id)
      raise ConfigurationError, "task_id must not be empty" unless id

      response = perform_request(
        :get,
        "/api/v1/jobs/recordInfo",
        query: { "taskId" => id },
        auth_required: true
      )
      parse_envelope(response)
    end

    # Sends an OpenAI-compatible chat completion request to `POST /v1/chat/completions`.
    #
    # @param model [String] Chat model identifier (for example `"deepseek/deepseek-v3/chat"`).
    # @param messages [Array<Hash>] Conversation messages (`role` and `content`).
    # @param temperature [Float, nil] Optional sampling temperature.
    # @param top_p [Float, nil] Optional nucleus sampling parameter.
    # @param max_tokens [Integer, nil] Optional maximum output tokens.
    # @param extra [Hash] Additional model parameters forwarded in the request body.
    # @param idempotency_key [String, nil] Optional `Idempotency-Key` header.
    # @return [Hash] Parsed OpenAI-compatible completion payload (with `"spicy_task_id"` when
    #   the server returns `X-Spicy-Task-Id`).
    # @raise [SpicyAPI::APIError] on HTTP or OpenAI-formatted error responses.
    def chat_completions(
      model:,
      messages:,
      temperature: nil,
      top_p: nil,
      max_tokens: nil,
      extra: {},
      idempotency_key: nil
    )
      payload = extra.transform_keys(&:to_s)
      payload["model"] = model
      payload["messages"] = messages
      payload["temperature"] = temperature unless temperature.nil?
      payload["top_p"] = top_p unless top_p.nil?
      payload["max_tokens"] = max_tokens unless max_tokens.nil?

      headers = {}
      idem = normalize_optional(idempotency_key)
      headers["Idempotency-Key"] = idem if idem

      response = perform_request(
        :post,
        "/v1/chat/completions",
        headers: headers,
        body: payload,
        auth_required: true
      )
      parse_chat_response(response)
    end

    private

    def perform_request(method, path, query: {}, headers: {}, body: nil, auth_required: true, read_timeout: @read_timeout)
      key = auth_required ? require_api_key! : @api_key
      uri = build_uri(path, query)

      request_class = method == :post ? Net::HTTP::Post : Net::HTTP::Get
      request = request_class.new(uri.request_uri)
      request["Accept"] = "application/json"
      request["User-Agent"] = USER_AGENT
      request["Authorization"] = "Bearer #{key}" if key
      headers.each { |k, v| request[k] = v }

      unless body.nil?
        request["Content-Type"] = "application/json"
        request.body = JSON.generate(body)
      end

      http = @http_factory.call(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = @open_timeout
      http.read_timeout = read_timeout

      http.start { |conn| conn.request(request) }
    rescue Timeout::Error, SocketError, SystemCallError, IOError, OpenSSL::SSL::SSLError => e
      raise TransportError, "HTTP transport failure: #{redact(e.message)}", cause: nil
    end

    def valid_usd?(value)
      value.is_a?(String) && /\A[0-9]+(?:\.[0-9]{1,9})?\z/.match?(value)
    end

    def redact(value)
      return value unless @api_key

      case value
      when String then value.gsub(@api_key, "[REDACTED]")
      when Hash then value.to_h { |name, item| [redact(name), redact(item)] }
      when Array then value.map { |item| redact(item) }
      else value
      end
    end

    def api_error(message, status:, code: nil, request_id: nil, body: nil)
      APIError.new(redact(message), status: status, code: redact(code),
                   request_id: redact(request_id&.to_s), body: redact(body))
    end

    def parse_envelope(response)
      status = response.code.to_i
      raw = response.body.to_s.strip
      parsed = parse_json_or_nil(raw)

      if status < 200 || status >= 300
        if parsed.is_a?(Hash)
          message = parsed["msg"].to_s.strip
          message = "Request failed with HTTP #{status}" if message.empty?
          raise api_error(
            message,
            status: status,
            code: parsed["code"]&.to_s,
            request_id: parsed["request_id"],
            body: parsed
          )
        end

        raise api_error(
          raw.empty? ? "Request failed with HTTP #{status}" : raw,
          status: status,
          body: raw
        )
      end

      unless parsed.is_a?(Hash)
        raise api_error("Expected a JSON envelope from SpicyAPI", status: status, body: raw)
      end

      if parsed["code"] != 200
        message = parsed["msg"].to_s.strip
        message = "Unexpected API envelope code #{parsed['code']}" if message.empty?
        raise api_error(
          message,
          status: status,
          code: parsed["code"]&.to_s,
          request_id: parsed["request_id"],
          body: parsed
        )
      end

      data = parsed["data"]
      if data.nil?
        raise api_error(
          "Response envelope succeeded without a data payload",
          status: status,
          request_id: parsed["request_id"],
          body: parsed
        )
      end

      data
    end

    def parse_chat_response(response)
      status = response.code.to_i
      raw = response.body.to_s.strip
      parsed = parse_json_or_nil(raw)

      if status < 200 || status >= 300 || (parsed.is_a?(Hash) && parsed.key?("error"))
        raise build_chat_error(status, parsed, raw)
      end

      unless parsed.is_a?(Hash)
        raise api_error("Expected a JSON object from /v1/chat/completions", status: status, body: raw)
      end

      task_id = response["x-spicy-task-id"]
      parsed["spicy_task_id"] = task_id if task_id && !task_id.empty?
      parsed
    end

    def build_chat_error(status, parsed, raw)
      if parsed.is_a?(Hash) && parsed["error"].is_a?(Hash)
        err = parsed["error"]
        message = err["message"].to_s.strip
        message = "Chat completion failed with HTTP #{status}" if message.empty?
        code = err["code"] || err["type"]
        return api_error(
          message,
          status: status,
          code: code&.to_s,
          request_id: parsed["request_id"],
          body: parsed
        )
      end

      api_error(
        raw.empty? ? "Chat completion failed with HTTP #{status}" : raw,
        status: status,
        body: parsed || raw
      )
    end

    def parse_json_or_nil(text)
      return nil if text.empty?

      JSON.parse(text)
    rescue JSON::ParserError
      nil
    end

    def build_uri(path, query)
      uri = URI.parse("#{@base_url}#{path}")
      uri.query = URI.encode_www_form(query) unless query.empty?
      uri
    end

    def require_api_key!
      return @api_key if @api_key

      raise ConfigurationError, "An API key is required; set SPICY_API_KEY or pass api_key: to SpicyAPI::Client.new"
    end

    def normalize_optional(value)
      return nil if value.nil?

      trimmed = value.to_s.strip
      trimmed.empty? ? nil : trimmed
    end

    def normalize_base_url(value)
      trimmed = value.to_s.strip.sub(%r{/+\z}, "")
      uri = URI.parse(trimmed)
      unless %w[http https].include?(uri.scheme) && uri.host && !uri.host.empty?
        raise ConfigurationError, "base_url must be an absolute http:// or https:// URL"
      end

      if uri.userinfo || uri.query || uri.fragment
        raise ConfigurationError, "base_url must not include credentials, a query or a fragment"
      end

      trimmed
    rescue URI::InvalidURIError
      raise ConfigurationError, "base_url must be a valid URL", cause: nil
    end

    def validate_non_negative!(name, value)
      return if value.nil?

      return if value.is_a?(Integer) && value >= 0

      raise ConfigurationError, "#{name} must be a non-negative integer"
    end
  end
end
