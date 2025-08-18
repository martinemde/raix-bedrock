# frozen_string_literal: true

require_relative "bedrock/version"
require_relative "bedrock/provider"
require_relative "bedrock/openai_proxy"

module Raix
  module Bedrock
    class Error < StandardError; end
  end
end
