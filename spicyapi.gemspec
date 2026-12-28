# frozen_string_literal: true

require_relative "lib/spicyapi/version"

Gem::Specification.new do |spec|
  spec.name = "spicyapi"
  spec.version = SpicyAPI::VERSION
  spec.authors = ["SpicyAPI"]
  spec.email = ["support@spicyapi.ai"]

  spec.summary = "Ruby client for SpicyAPI generative media and chat completions."
  spec.description = "Zero-dependency Ruby SDK for SpicyAPI (https://spicyapi.ai) providing " \
                     "public model catalog discovery, USD job quoting, async media task " \
                     "submission and polling, and OpenAI-compatible chat completions."
  spec.homepage = "https://spicyapi.ai"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.1.0"

  spec.metadata = {
    "homepage_uri" => "https://spicyapi.ai",
    "documentation_uri" => "https://docs.spicyapi.ai",
    "source_code_uri" => "https://github.com/spicyapi-ai/spicyapi-ruby",
    "bug_tracker_uri" => "https://github.com/spicyapi-ai/spicyapi-ruby/issues",
    "changelog_uri" => "https://github.com/spicyapi-ai/spicyapi-ruby/blob/main/CHANGELOG.md",
    "rubygems_mfa_required" => "true"
  }

  spec.files = Dir.glob("lib/**/*.rb") + %w[LICENSE README.md CHANGELOG.md SECURITY.md .yardopts]
  spec.require_paths = ["lib"]
end
