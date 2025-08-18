# frozen_string_literal: true

require "spec_helper"

RSpec.describe Raix::Bedrock::Provider do
  let(:bedrock_client) { instance_double(Aws::BedrockRuntime::Client) }
  let(:messages) { [{ role: "user", content: "Hello" }] }
  let(:provider) { described_class.new }

  before do
    allow(Aws::BedrockRuntime::Client).to receive(:new).and_return(bedrock_client)
  end

  describe "#initialize" do
    it "creates a Bedrock client with default region" do
      # Clear environment variables for this test
      allow(ENV).to receive(:[]).with("AWS_REGION").and_return(nil)
      allow(ENV).to receive(:[]).with("AMAZON_REGION").and_return(nil)
      allow(ENV).to receive(:[]).with("AWS_DEFAULT_REGION").and_return(nil)

      expect(Aws::BedrockRuntime::Client).to receive(:new).with(region: "us-east-1")
      described_class.new
    end

    it "respects custom region" do
      expect(Aws::BedrockRuntime::Client).to receive(:new).with(region: "us-west-2")
      described_class.new(region: "us-west-2")
    end

    it "uses environment variable for region" do
      allow(ENV).to receive(:[]).with("AWS_REGION").and_return("eu-west-1")
      allow(ENV).to receive(:[]).with("AMAZON_REGION").and_return(nil)
      allow(ENV).to receive(:[]).with("AWS_DEFAULT_REGION").and_return(nil)

      expect(Aws::BedrockRuntime::Client).to receive(:new).with(region: "eu-west-1")
      described_class.new
    end
  end

  describe "#request" do
    let(:bedrock_response) do
      double("BedrockResponse",
             output: double("Output",
                            message: double("Message",
                                            content: [double("Content", text: "Hello from Bedrock", tool_use: nil)])),
             usage: double("Usage",
                           input_tokens: 10,
                           output_tokens: 5,
                           total_tokens: 15))
    end

    before do
      allow(bedrock_client).to receive(:converse).and_return(bedrock_response)
    end

    it "converts OpenAI messages to Bedrock format and makes a request" do
      expected_bedrock_params = {
        model_id: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: [{ role: "user", content: [{ text: "Hello" }] }],
        inference_config: { max_tokens: 1024 }
      }

      expect(bedrock_client).to receive(:converse).with(expected_bedrock_params)

      result = provider.request(
        params: {},
        model: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: messages
      )

      expect(result).to eq({
                             "choices" => [{
                               "message" => {
                                 "role" => "assistant",
                                 "content" => "Hello from Bedrock"
                               }
                             }],
                             "usage" => {
                               "input_tokens" => 10,
                               "output_tokens" => 5,
                               "total_tokens" => 15
                             }
                           })
    end

    it "handles system messages" do
      messages_with_system = [
        { role: "system", content: "You are a helpful assistant" },
        { role: "user", content: "Hello" }
      ]

      expected_bedrock_params = {
        model_id: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        system: [{ text: "You are a helpful assistant" }],
        messages: [{ role: "user", content: [{ text: "Hello" }] }],
        inference_config: { max_tokens: 1024 }
      }

      expect(bedrock_client).to receive(:converse).with(expected_bedrock_params)

      provider.request(
        params: {},
        model: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: messages_with_system
      )
    end

    it "handles tool calls from assistant" do
      messages_with_tools = [
        { role: "user", content: "What's the weather?" },
        {
          role: "assistant",
          content: "I'll check the weather for you.",
          tool_calls: [{
            id: "call_123",
            type: "function",
            function: { name: "get_weather", arguments: '{"location": "New York"}' }
          }]
        }
      ]

      expected_bedrock_params = {
        model_id: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: [
          { role: "user", content: [{ text: "What's the weather?" }] },
          {
            role: "assistant",
            content: [
              { text: "I'll check the weather for you." },
              {
                tool_use: {
                  tool_use_id: "call_123",
                  name: "get_weather",
                  input: { "location" => "New York" }
                }
              }
            ]
          }
        ],
        inference_config: { max_tokens: 1024 }
      }

      expect(bedrock_client).to receive(:converse).with(expected_bedrock_params)

      provider.request(
        params: {},
        model: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: messages_with_tools
      )
    end

    it "handles tool results" do
      messages_with_tool_result = [
        { role: "user", content: "What's the weather?" },
        { role: "tool", tool_call_id: "call_123", content: "Sunny, 72°F" }
      ]

      expected_bedrock_params = {
        model_id: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: [
          { role: "user", content: [{ text: "What's the weather?" }] },
          {
            role: "user",
            content: [{
              tool_result: {
                tool_use_id: "call_123",
                content: [{ text: "Sunny, 72°F" }],
                status: "success"
              }
            }]
          }
        ],
        inference_config: { max_tokens: 1024 }
      }

      expect(bedrock_client).to receive(:converse).with(expected_bedrock_params)

      provider.request(
        params: {},
        model: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: messages_with_tool_result
      )
    end

    it "maps inference parameters" do
      expected_bedrock_params = {
        model_id: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: [{ role: "user", content: [{ text: "Hello" }] }],
        inference_config: {
          temperature: 0.7,
          max_tokens: 2000,
          top_p: 0.9
        }
      }

      expect(bedrock_client).to receive(:converse).with(expected_bedrock_params)

      provider.request(
        params: { temperature: 0.7, max_tokens: 2000, top_p: 0.9 },
        model: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: messages
      )
    end

    it "clamps max tokens to 8192" do
      expected_bedrock_params = {
        model_id: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: [{ role: "user", content: [{ text: "Hello" }] }],
        inference_config: { max_tokens: 8192 }
      }

      expect(bedrock_client).to receive(:converse).with(expected_bedrock_params)

      provider.request(
        params: { max_tokens: 10_000 },
        model: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: messages
      )
    end

    it "handles tools parameter and converts to Bedrock format" do
      tools = [{
        type: "function",
        function: {
          name: "get_weather",
          description: "Get the weather for a location",
          parameters: {
            type: "object",
            properties: {
              location: { type: "string" }
            },
            required: ["location"]
          }
        }
      }]

      expected_bedrock_params = {
        model_id: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: [{ role: "user", content: [{ text: "Hello" }] }],
        inference_config: { max_tokens: 1024 },
        tool_config: {
          tools: [{
            tool_spec: {
              name: "get_weather",
              description: "Get the weather for a location",
              input_schema: {
                json: {
                  "type" => "object",
                  "properties" => {
                    "location" => { "type" => "string" }
                  },
                  "required" => ["location"]
                }
              }
            }
          }]
        }
      }

      expect(bedrock_client).to receive(:converse).with(expected_bedrock_params)

      provider.request(
        params: { tools: tools },
        model: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: messages
      )
    end

    it "handles tool_choice parameter" do
      tools = [{
        type: "function",
        function: { name: "test_tool", description: "Test", parameters: {} }
      }]

      # Test auto tool choice
      expected_params = hash_including(
        tool_config: hash_including(
          tool_choice: { auto: {} }
        )
      )
      expect(bedrock_client).to receive(:converse).with(expected_params)

      provider.request(
        params: { tools: tools, tool_choice: "auto" },
        model: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: messages
      )

      # Test required tool choice
      expected_params = hash_including(
        tool_config: hash_including(
          tool_choice: { any: {} }
        )
      )
      expect(bedrock_client).to receive(:converse).with(expected_params)

      provider.request(
        params: { tools: tools, tool_choice: "required" },
        model: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: messages
      )

      # Test none tool choice (removes tool_config)
      expected_params = hash_not_including(:tool_config)
      expect(bedrock_client).to receive(:converse).with(expected_params)

      provider.request(
        params: { tools: tools, tool_choice: "none" },
        model: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: messages
      )
    end

    it "converts Bedrock response with tool calls to OpenAI format" do
      tool_response = double("BedrockResponse",
                             output: double("Output",
                                            message: double("Message",
                                                            content: [
                                                              double("Content", text: nil, tool_use: double("ToolUse",
                                                                                                            tool_use_id: "tool_123",
                                                                                                            name: "get_weather",
                                                                                                            input: { "location" => "NYC" }))
                                                            ])),
                             usage: double("Usage",
                                           input_tokens: 20,
                                           output_tokens: 10,
                                           total_tokens: 30))

      allow(bedrock_client).to receive(:converse).and_return(tool_response)

      result = provider.request(
        params: {},
        model: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: messages
      )

      expect(result).to eq({
                             "choices" => [{
                               "message" => {
                                 "role" => "assistant",
                                 "content" => nil,
                                 "tool_calls" => [{
                                   "id" => "tool_123",
                                   "type" => "function",
                                   "function" => {
                                     "name" => "get_weather",
                                     "arguments" => '{"location":"NYC"}'
                                   }
                                 }]
                               }
                             }],
                             "usage" => {
                               "input_tokens" => 20,
                               "output_tokens" => 10,
                               "total_tokens" => 30
                             }
                           })
    end

    it "ignores streaming parameter" do
      expect(bedrock_client).to receive(:converse) do |params|
        expect(params).not_to have_key(:stream)
        expect(params).not_to have_key(:stream_options)
        bedrock_response
      end

      provider.request(
        params: { stream: true },
        model: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: messages
      )
    end

    it "uses default model when none provided" do
      expected_params = hash_including(
        model_id: "us.anthropic.claude-sonnet-4-20250514-v1:0"
      )

      expect(bedrock_client).to receive(:converse).with(expected_params)

      provider.request(
        params: {},
        model: nil,
        messages: messages
      )
    end
  end

  describe "#chat" do
    let(:bedrock_response) do
      double("BedrockResponse",
             output: double("Output",
                            message: double("Message",
                                            content: [double("Content", text: "Hello from chat", tool_use: nil)])),
             usage: double("Usage",
                           input_tokens: 10,
                           output_tokens: 5,
                           total_tokens: 15))
    end

    before do
      allow(bedrock_client).to receive(:converse).and_return(bedrock_response)
    end

    it "extracts model and messages from parameters hash" do
      # This simulates how the OpenAI client interface would call chat
      parameters = {
        model: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: messages,
        temperature: 0.7,
        max_completion_tokens: 1000,
        stream_options: { include_usage: true }
      }

      # The provider should extract model and messages and pass the rest as params
      expect(provider).to receive(:request).with(
        params: {
          temperature: 0.7,
          max_completion_tokens: 1000,
          stream_options: { include_usage: true }
        },
        model: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: messages
      ).and_call_original

      result = provider.chat(parameters: parameters)

      expect(result["choices"][0]["message"]["content"]).to eq("Hello from chat")
    end

    it "handles parameters that have already been transformed by the caller" do
      # Simulates parameters after OpenAI client transformations
      # (max_tokens converted to max_completion_tokens, stream_options added, etc.)
      parameters = {
        model: "gpt-4",
        messages: messages,
        max_completion_tokens: 2000,
        stream_options: { include_usage: true }
        # temperature would have been removed for o-models
      }

      result = provider.chat(parameters: parameters)

      expect(result).to include("choices", "usage")
    end

    it "works with minimal parameters" do
      parameters = {
        model: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: messages
      }

      result = provider.chat(parameters: parameters)

      expect(result).to include("choices", "usage")
    end

    it "handles tool calls in chat interface" do
      tool_response = double("BedrockResponse",
                             output: double("Output",
                                            message: double("Message",
                                                            content: [
                                                              double("Content", text: nil, tool_use: double("ToolUse",
                                                                                                            tool_use_id: "tool_456",
                                                                                                            name: "calculator",
                                                                                                            input: {
                                                                                                              "operation" => "add", "a" => 5, "b" => 3
                                                                                                            }))
                                                            ])),
                             usage: double("Usage", input_tokens: 15, output_tokens: 8, total_tokens: 23))

      allow(bedrock_client).to receive(:converse).and_return(tool_response)

      parameters = {
        model: "us.anthropic.claude-3-7-sonnet-20250219-v1:0",
        messages: [{ role: "user", content: "What is 5 + 3?" }],
        tools: [{
          type: "function",
          function: {
            name: "calculator",
            description: "Perform basic math operations",
            parameters: {
              type: "object",
              properties: {
                operation: { type: "string", enum: %w[add subtract multiply divide] },
                a: { type: "number" },
                b: { type: "number" }
              },
              required: %w[operation a b]
            }
          }
        }],
        tool_choice: "auto"
      }

      result = provider.chat(parameters: parameters)

      expect(result["choices"][0]["message"]["tool_calls"]).to eq([{
                                                                    "id" => "tool_456",
                                                                    "type" => "function",
                                                                    "function" => {
                                                                      "name" => "calculator",
                                                                      "arguments" => '{"operation":"add","a":5,"b":3}'
                                                                    }
                                                                  }])
    end

    it "handles mixed content (text + tool calls)" do
      mixed_response = double("BedrockResponse",
                              output: double("Output",
                                             message: double("Message",
                                                             content: [
                                                               double("Content", text: "I'll calculate that for you.",
                                                                                 tool_use: nil),
                                                               double("Content", text: nil, tool_use: double("ToolUse",
                                                                                                             tool_use_id: "calc_123",
                                                                                                             name: "calculator",
                                                                                                             input: {
                                                                                                               "operation" => "multiply", "a" => 7, "b" => 8
                                                                                                             }))
                                                             ])),
                              usage: double("Usage", input_tokens: 20, output_tokens: 15, total_tokens: 35))

      allow(bedrock_client).to receive(:converse).and_return(mixed_response)

      parameters = {
        model: "us.anthropic.claude-3-7-sonnet-20250219-v1:0",
        messages: [{ role: "user", content: "What is 7 times 8?" }],
        tools: [{
          type: "function",
          function: { name: "calculator", parameters: {} }
        }]
      }

      result = provider.chat(parameters: parameters)

      # For mixed content, OpenAI format typically puts tool_calls but not content
      expect(result["choices"][0]["message"]["content"]).to be_nil
      expect(result["choices"][0]["message"]["tool_calls"]).to have_attributes(size: 1)
    end

    it "preserves all parameter types through chat interface" do
      # Test that various parameter types are preserved correctly
      parameters = {
        model: "gpt-4",
        messages: messages,
        max_completion_tokens: 4096,
        temperature: 0.5,
        top_p: 0.95,
        stop: %w[STOP END],
        presence_penalty: 0.1,
        frequency_penalty: 0.2,
        logit_bias: { "50256" => -100 },
        user: "test-user-123"
      }

      # Should pass through all these parameters correctly
      expect(bedrock_client).to receive(:converse) do |args|
        expect(args[:inference_config]).to include(
          temperature: 0.5,
          top_p: 0.95,
          max_tokens: 4096
        )
        bedrock_response
      end

      result = provider.chat(parameters: parameters)
      expect(result).to include("choices", "usage")
    end

    it "handles empty messages array gracefully" do
      parameters = {
        model: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        messages: []
      }

      expect(bedrock_client).to receive(:converse).with(
        hash_including(messages: [])
      ).and_return(bedrock_response)

      result = provider.chat(parameters: parameters)
      expect(result).to include("choices", "usage")
    end

    it "handles nil model by using default" do
      parameters = {
        messages: messages,
        temperature: 0.8
      }

      expect(bedrock_client).to receive(:converse).with(
        hash_including(model_id: "us.anthropic.claude-sonnet-4-20250514-v1:0")
      ).and_return(bedrock_response)

      result = provider.chat(parameters: parameters)
      expect(result).to include("choices", "usage")
    end

    it "handles prediction parameters correctly in chat interface" do
      parameters = {
        model: "gpt-4",
        messages: messages,
        prediction: { type: "content", content: "The answer is" },
        max_completion_tokens: 100 # This should be preserved in prediction mode
      }

      # In prediction mode, max_completion_tokens should be kept
      expect(provider).to receive(:request).with(
        params: hash_including(
          prediction: { type: "content", content: "The answer is" },
          max_completion_tokens: 100
        ),
        model: "gpt-4",
        messages: messages
      ).and_call_original

      provider.chat(parameters: parameters)
    end

    it "handles complex message history with tool interactions" do
      complex_messages = [
        { role: "system", content: "You are a helpful assistant with access to tools." },
        { role: "user", content: "What's the weather in Paris?" },
        {
          role: "assistant",
          content: "I'll check the weather for you.",
          tool_calls: [{
            id: "call_001",
            type: "function",
            function: { name: "get_weather", arguments: '{"location":"Paris","unit":"celsius"}' }
          }]
        },
        { role: "tool", tool_call_id: "call_001", content: "Temperature: 18°C, Condition: Partly cloudy" },
        { role: "assistant", content: "The weather in Paris is currently 18°C and partly cloudy." }
      ]

      parameters = {
        model: "us.anthropic.claude-3-7-sonnet-20250219-v1:0",
        messages: complex_messages,
        tools: [{
          type: "function",
          function: {
            name: "get_weather",
            description: "Get weather information",
            parameters: {
              type: "object",
              properties: {
                location: { type: "string" }
              }
            }
          }
        }]
      }

      # Just verify it processes without error and calls converse
      expect(bedrock_client).to receive(:converse).and_return(bedrock_response)

      result = provider.chat(parameters: parameters)
      expect(result).to include("choices", "usage")
    end
  end
end
