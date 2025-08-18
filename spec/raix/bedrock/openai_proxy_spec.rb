# frozen_string_literal: true

require "spec_helper"

RSpec.describe Raix::Bedrock::OpenAIProxy do
  let(:provider) { instance_double(Raix::Bedrock::Provider) }
  let(:proxy) { described_class.new(provider) }

  describe "#initialize" do
    it "accepts an existing provider" do
      expect(proxy.instance_variable_get(:@provider)).to eq(provider)
    end

    it "creates a new provider if none provided" do
      proxy = described_class.new(region: "us-west-2", model: "test-model")
      expect(proxy.instance_variable_get(:@provider)).to be_a(Raix::Bedrock::Provider)
    end
  end

  describe "#chat" do
    it "delegates to the provider's chat method" do
      parameters = {
        model: "test-model",
        messages: [{ role: "user", content: "Hello" }],
        temperature: 0.7
      }

      expect(provider).to receive(:chat).with(parameters: parameters)

      proxy.chat(parameters: parameters)
    end

    it "passes through the exact parameters hash" do
      complex_params = {
        model: "gpt-4",
        messages: [
          { role: "system", content: "You are helpful" },
          { role: "user", content: "Hi" }
        ],
        max_completion_tokens: 1000,
        stream_options: { include_usage: true },
        tools: [{ type: "function", function: { name: "test" } }],
        tool_choice: "auto"
      }

      expect(provider).to receive(:chat).with(parameters: complex_params)

      proxy.chat(parameters: complex_params)
    end
  end
end
