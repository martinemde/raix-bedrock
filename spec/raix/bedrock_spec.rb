# frozen_string_literal: true

RSpec.describe Raix::Bedrock do
  it "has a version number" do
    expect(Raix::Bedrock::VERSION).not_to be nil
  end

  it "provides a Bedrock provider for Raix" do
    expect(Raix::Bedrock::Provider).to be_a(Class)
  end
end
