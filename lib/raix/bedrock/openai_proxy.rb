# frozen_string_literal: true

module Raix
  module Bedrock
    # A proxy class that allows Raix to use the Bedrock provider as an OpenAI client.
    # This provides backward compatibility if the provider interface is not accepted upstream.
    class OpenAIProxy
      def initialize(provider = nil, **provider_options)
        @provider = provider || Provider.new(**provider_options)
      end

      def chat(parameters:)
        @provider.chat(parameters: parameters)
      end
    end
  end
end
