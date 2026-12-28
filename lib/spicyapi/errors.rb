# frozen_string_literal: true

module SpicyAPI
  # Base exception class for all errors raised by the `spicyapi` gem.
  class Error < StandardError; end

  # Raised when client configuration or required credentials are missing or invalid.
  class ConfigurationError < Error; end

  # Raised when a network or socket failure prevents receiving an HTTP response.
  class TransportError < Error; end

  # Raised when SpicyAPI returns a non-2xx HTTP status or an API error envelope.
  class APIError < Error
    # @return [Integer] HTTP status code returned by the API.
    attr_reader :status

    # @return [String, nil] SpicyAPI business error code or OpenAI error code/type.
    attr_reader :code

    # @return [String, nil] Server `request_id` for support inquiries (`support@spicyapi.ai`).
    attr_reader :request_id

    # @return [Object, nil] Parsed JSON response body when available, otherwise raw string.
    attr_reader :body

    # @param message [String] Human-readable error explanation.
    # @param status [Integer] HTTP status code.
    # @param code [String, nil] Optional API error code.
    # @param request_id [String, nil] Optional server correlation ID.
    # @param body [Object, nil] Optional parsed or raw response body.
    def initialize(message, status:, code: nil, request_id: nil, body: nil)
      @status = status
      @code = code
      @request_id = request_id
      @body = body
      super(format_message(message, status, code, request_id))
    end

    private

    def format_message(message, status, code, request_id)
      parts = ["HTTP #{status}"]
      parts << "code #{code}" if code && !code.empty?
      parts << "request_id #{request_id}" if request_id && !request_id.empty?
      "SpicyAPI error (#{parts.join(', ')}): #{message}"
    end
  end
end
