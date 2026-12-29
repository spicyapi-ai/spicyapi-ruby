# spicyapi

Zero-dependency Ruby client for [SpicyAPI](https://spicyapi.ai) — unified access to image, video,
audio, and chat models with upfront USD quoting and pay-as-you-go billing.

- Platform: <https://spicyapi.ai>
- Documentation: <https://spicyapi.ai/docs>
- Support: `support@spicyapi.ai`

## Installation

Add `spicyapi` to your `Gemfile`:

```ruby
gem "spicyapi"
```

Or install directly:

```bash
gem install spicyapi
```

Requires Ruby 3.1 or newer and uses only Ruby's standard library (`net/http`, `json`, `uri`).

## Authentication

Export your SpicyAPI key:

```bash
export SPICY_API_KEY="sk-spicy-..."
```

## Quick Start

```ruby
require "spicyapi"

client = SpicyAPI.new

# 1. Inspect the public model catalog (works without an API key)
catalog = client.list_models(locale: "en")
puts "Catalog models: #{catalog['items'].length}"

# 2. Price a generation in USD before submitting
input = { prompt: "Minimalist stoneware pitcher on warm linen" }
quote = client.quote(model: "bytedance/seedream-5.5/edit", input: input)
puts "Quote #{quote['quoteId']}: #{quote['estimatedCost']} #{quote['currency']}"

# 3. Create an asynchronous task pinned to the quote
created = client.create_task(
  model: quote["model"],
  input: input,
  quote_id: quote["quoteId"],
  expected_cost: quote["estimatedCost"],
  idempotency_key: "stoneware-render-001",
  wait_seconds: 15
)

# 4. Inspect task status and output assets
record = client.get_task(created["taskId"])
puts "Task #{record['taskId']}: #{record['state']} (terminal=#{SpicyAPI.terminal_state?(record['state'])})"

# 5. Run an OpenAI-compatible chat completion
chat = client.chat_completions(
  model: "deepseek/deepseek-v3/chat",
  messages: [{ role: "user", content: "List SpicyAPI task states." }]
)
puts chat.dig("choices", 0, "message", "content")
```

## Endpoints Covered

| Method | HTTP Route | Auth |
| --- | --- | --- |
| `Client#list_models` | `GET /console/v1/catalog/models` | Public |
| `Client#quote` | `POST /api/v1/jobs/quote` | Bearer |
| `Client#create_task` | `POST /api/v1/jobs/createTask` | Bearer |
| `Client#get_task` | `GET /api/v1/jobs/recordInfo` | Bearer |
| `Client#chat_completions` | `POST /v1/chat/completions` | Bearer |

## Development

```bash
bundle install
bundle exec ruby -Ilib:test test/spicyapi_test.rb
gem build spicyapi.gemspec
```

## License

MIT — see [LICENSE](LICENSE).
