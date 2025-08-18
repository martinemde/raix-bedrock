# frozen_string_literal: true

require "json"
require "securerandom"
require "aws-sdk-bedrockruntime"

module Raix
  module Bedrock
    # Bedrock provider for Raix.
    class Provider
      attr_reader :client

      def initialize(
        # Prefer inference profile IDs for models that don't support on-demand throughput
        model: "us.anthropic.claude-sonnet-4-20250514-v1:0",
        # Alternative with tools: "us.anthropic.claude-3-7-sonnet-20250219-v1:0",
        region: ENV["AWS_REGION"] || ENV["AMAZON_REGION"] || ENV["AWS_DEFAULT_REGION"] || "us-east-1"
      )
        @model = model
        @client = Aws::BedrockRuntime::Client.new(region: region)
      end

      # Support for configure.openai_client = Raix::Bedrock::Provider.new(...)
      # You must tell Raix to use openai in your configuration.
      def chat(parameters:)
        # Extract model and messages from the parameters hash
        # These were merged in by the caller
        params = parameters.dup
        model = params.delete(:model)
        messages = params.delete(:messages)

        # The caller has already modified params:
        # - Converted max_tokens to max_completion_tokens (unless prediction mode)
        # - Added stream_options if streaming
        # - Removed temperature for certain models
        # We just pass these through as-is since they're already in the expected format

        # Call the main request method
        request(params: params, model: model, messages: messages)
      end

      # Support for configure.register_provider(:bedrock, Raix::Bedrock::Provider.new(...))
      def request(params:, model:, messages:)
        params = params.dup

        # Remove streaming option - Bedrock Converse API doesn't support streaming
        params.delete(:stream)

        # Convert OpenAI messages to Bedrock format
        system_blocks = []
        convo_messages = []

        messages.each do |m|
          role = (m[:role] || m["role"]).to_s
          content = m[:content] || m["content"]

          # OpenAI tool result messages → Bedrock tool_result on a user message
          if role == "tool"
            tool_call_id = m[:tool_call_id] || m["tool_call_id"]
            next unless tool_call_id

            tool_text = content.to_s.strip
            convo_messages << {
              role: "user",
              content: [
                {
                  tool_result: {
                    tool_use_id: tool_call_id,
                    content: tool_text.empty? ? [] : [{ text: tool_text }],
                    status: "success"
                  }
                }
              ]
            }
            next
          end

          case role
          when "system"
            sys_text = content.to_s.strip
            system_blocks << { text: sys_text } unless sys_text.empty?
          when "user"
            user_text = content.to_s.strip
            next if user_text.empty?

            convo_messages << { role: "user", content: [{ text: user_text }] }
          when "assistant"
            blocks = []
            # Add text content first if present
            asst_text = content.to_s.strip
            blocks << { text: asst_text } unless asst_text.empty?

            # Then add tool_calls
            tool_calls = m[:tool_calls] || m["tool_calls"]
            if tool_calls.is_a?(Array)
              tool_calls.each do |tc|
                fn = tc[:function] || tc["function"] || {}
                name = fn[:name] || fn["name"]
                next unless name

                args = fn[:arguments] || fn["arguments"] || "{}"
                input_obj = begin
                  args.is_a?(String) ? JSON.parse(args) : args
                rescue StandardError
                  {}
                end
                tu_id = tc[:id] || tc["id"] || SecureRandom.uuid
                blocks << { tool_use: { tool_use_id: tu_id, name: name, input: input_obj } }
              end
            end
            convo_messages << { role: "assistant", content: blocks } if blocks.any?
          end
        end

        # Normalize messages
        normalized_messages = normalize_messages(convo_messages)

        # Build Bedrock parameters
        bedrock_params = {
          model_id: model || @model,
          messages: normalized_messages
        }
        bedrock_params[:system] = system_blocks unless system_blocks.empty?

        # Map inference config
        inference_config = build_inference_config(params)
        bedrock_params[:inference_config] = inference_config unless inference_config.empty?

        # Map tools if provided
        if params[:tools].is_a?(Array) && !params[:tools].empty?
          tool_config = build_tool_config(params[:tools], params[:tool_choice])
          bedrock_params[:tool_config] = tool_config if tool_config
        end

        # Make the Bedrock API call
        response = @client.converse(bedrock_params)

        # Convert Bedrock response to OpenAI format
        convert_response(response)
      end

      private

      def normalize_messages(messages)
        messages.filter_map do |msg|
          blocks = (msg[:content] || []).filter_map do |blk|
            if blk[:text]
              txt = blk[:text].to_s.strip
              next nil if txt.empty?

              { text: txt }
            elsif blk[:tool_use]
              blk
            elsif blk[:tool_result]
              normalize_tool_result(blk[:tool_result])
            end
          end
          next if blocks.empty?

          { role: msg[:role], content: blocks }
        end
      end

      def normalize_tool_result(tool_result)
        content = (tool_result[:content] || []).filter_map do |c|
          if c[:text]
            t = c[:text].to_s.strip
            next nil if t.empty?

            { text: t }
          else
            c
          end
        end
        # Ensure at least one content block exists
        content = [{ json: {} }] if content.empty?
        { tool_result: tool_result.merge(content: content) }
      end

      def build_inference_config(params)
        config = {}
        # Clamp max tokens to model limits; default sensibly if absent
        max_tokens = params[:max_tokens] || params[:max_completion_tokens] || 1024
        max_tokens = [max_tokens.to_i, 8192].min

        config[:temperature] = params[:temperature] if params[:temperature]
        config[:max_tokens] = max_tokens
        config[:top_p] = params[:top_p] if params[:top_p]
        config
      end

      def build_tool_config(tools, tool_choice)
        bedrock_tools = tools.filter_map do |t|
          next unless (t[:type] || t["type"]).to_s == "function"

          fn = t[:function] || t["function"] || {}
          name = fn[:name] || fn["name"]
          next unless name

          desc = fn[:description] || fn["description"] || ""
          schema = fn[:parameters] || fn["parameters"] || {}
          # Convert schema to use string keys for AWS compatibility
          schema_json = JSON.parse(JSON.generate(schema))
          { tool_spec: { name: name.to_s, description: desc, input_schema: { json: schema_json } } }
        end

        return nil if bedrock_tools.empty?

        config = { tools: bedrock_tools }

        # Map tool_choice
        if tool_choice
          if tool_choice.is_a?(String)
            case tool_choice
            when "auto"
              config[:tool_choice] = { auto: {} }
            when "any", "required"
              config[:tool_choice] = { any: {} }
            when "none"
              return nil
            end
          elsif tool_choice.is_a?(Hash)
            tc_type = tool_choice[:type] || tool_choice["type"]
            if tc_type.to_s == "function"
              fn = tool_choice[:function] || tool_choice["function"] || {}
              name = fn[:name] || fn["name"]
              config[:tool_choice] = { tool: { name: name } } if name
            end
          end
        end

        config
      end

      def convert_response(response)
        tool_calls = []
        text = +""

        (response.output&.message&.content || []).each do |c|
          text << c.text.to_s if c.respond_to?(:text) && c.text
          next unless c.respond_to?(:tool_use) && c.tool_use

          tu = c.tool_use
          args_json = begin
            input = tu.input
            # Ensure we have a proper hash with string keys
            if input.is_a?(Hash)
              stringified_input = JSON.parse(JSON.generate(input))
              JSON.dump(stringified_input)
            elsif input.is_a?(String)
              input
            else
              JSON.dump(input || {})
            end
          rescue StandardError => e
            warn "Error converting tool input: #{e.message}"
            "{}"
          end

          tool_calls << {
            "id" => tu.tool_use_id,
            "type" => "function",
            "function" => { "name" => tu.name, "arguments" => args_json }
          }
        end

        {
          "choices" => [
            {
              "message" => begin
                msg = { "role" => "assistant" }
                msg["content"] = (tool_calls.empty? ? text : nil)
                msg["tool_calls"] = tool_calls if tool_calls.any?
                msg
              end
            }
          ],
          "usage" => {
            "input_tokens" => response.usage&.input_tokens,
            "output_tokens" => response.usage&.output_tokens,
            "total_tokens" => response.usage&.total_tokens
          }
        }
      end
    end
  end
end
