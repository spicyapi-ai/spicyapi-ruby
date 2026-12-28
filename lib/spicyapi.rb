# frozen_string_literal: true

require_relative "spicyapi/version"
require_relative "spicyapi/errors"
require_relative "spicyapi/client"

# Official zero-dependency Ruby client for [SpicyAPI](https://spicyapi.ai).
#
# Full endpoint documentation and integration guides are published at
# {https://docs.spicyapi.ai}.
#
# @example Create a client from SPICY_API_KEY and quote a task
#   client = SpicyAPI.new
#   quote = client.quote(
#     model: "bytedance/seedream-5.5/edit",
#     input: { prompt: "Minimalist stoneware pitcher on linen" }
#   )
#   puts "#{quote['estimatedCost']} #{quote['currency']}"
#
# @see https://spicyapi.ai SpicyAPI platform
# @see https://docs.spicyapi.ai SpicyAPI documentation
module SpicyAPI
  # Terminal task states returned by `/api/v1/jobs/recordInfo`.
  TERMINAL_STATES = %w[succeeded failed canceled expired].freeze

  # Convenience constructor returning a configured {SpicyAPI::Client}.
  #
  # @param api_key [String, nil] Bearer token; defaults to `ENV["SPICY_API_KEY"]`.
  # @param base_url [String] API origin; defaults to {Client::DEFAULT_BASE_URL}.
  # @param open_timeout [Integer, Float] TCP/TLS connect timeout in seconds.
  # @param read_timeout [Integer, Float] HTTP read timeout in seconds.
  # @param http_factory [#call, nil] Optional HTTP client factory for custom transports or testing.
  # @return [SpicyAPI::Client]
  def self.new(
    api_key: ENV["SPICY_API_KEY"],
    base_url: Client::DEFAULT_BASE_URL,
    open_timeout: 10,
    read_timeout: 30,
    http_factory: nil
  )
    Client.new(
      api_key: api_key,
      base_url: base_url,
      open_timeout: open_timeout,
      read_timeout: read_timeout,
      http_factory: http_factory
    )
  end

  # Returns true once a task state will no longer transition.
  #
  # @param state [String, Symbol, nil] Task state string from `create_task` or `get_task`.
  # @return [Boolean]
  def self.terminal_state?(state)
    TERMINAL_STATES.include?(state.to_s)
  end
end
