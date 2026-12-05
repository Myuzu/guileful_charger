# typed: false

# rubocop:disable RSpec/DescribeClass, RSpec/ExampleLength, RSpec/MultipleExpectations
require "spec_helper"
require "open3"

RSpec.describe "OutboxMessage type contracts" do
  def typecheck(source)
    root = File.expand_path("../../..", __dir__)
    probe = "# typed: strict\n#{source}"

    Open3.capture2e(RbConfig.ruby, Gem.bin_path("sorbet", "srb"), "tc", "-e", probe, chdir: root)
  end

  it "infers concrete messages and composable model-specific relations" do
    output, status = typecheck(<<~RUBY)
      class TypedOutboxMessage < OutboxMessage; end

      extend T::Sig

      sig do
        params(
          subscription: Subscription,
          zoned_cutoff: ActiveSupport::TimeWithZone,
          association: OutboxMessage::PrivateAssociationRelation,
          collection: OutboxMessage::PrivateCollectionProxy
        ).void
      end
      def verify_outbox_contracts(subscription, zoned_cutoff, association, collection)
        message = OutboxMessage.enqueue!(topic: "subscription.paused", payload: { reason: nil, "nested" => [false] },
                                         aggregate: subscription, aggregate_version: subscription.state_version)
        T.assert_type!(message, OutboxMessage)
        T.assert_type!(message.aggregate_type, T.nilable(String))
        T.assert_type!(message.aggregate_id, T.nilable(String))
        T.assert_type!(message.aggregate_version, T.nilable(Integer))
        T.assert_type!(TypedOutboxMessage.enqueue!(topic: "example", payload: "body", aggregate: nil,
                                                    aggregate_version: nil), TypedOutboxMessage)
        T.assert_type!(OutboxMessage.enqueue!(topic: "example", payload: [Time.now, Object.new]), OutboxMessage)
        T.assert_type!(OutboxMessage.unpublished, OutboxMessage::PrivateRelation)
        T.assert_type!(OutboxMessage.where(topic: "example").unpublished, OutboxMessage::PrivateRelation)
        T.assert_type!(OutboxMessage.claimable(zoned_cutoff).order(:id).lock("FOR UPDATE SKIP LOCKED").limit(10).to_a,
                       T::Array[OutboxMessage])
        T.assert_type!(OutboxMessage.where(topic: "example").claimable(Time.now).first, T.nilable(OutboxMessage))
        T.assert_type!(association.claimable(Time.now).unpublished, OutboxMessage::PrivateAssociationRelation)
        T.assert_type!(collection.claimable(zoned_cutoff), OutboxMessage::PrivateAssociationRelation)
      end
    RUBY

    expect(status).to be_success, output
  end

  it "reports invalid typed metadata, cutoff types, and scope arities" do
    output, status = typecheck(<<~RUBY)
      extend T::Sig

      sig { params(collection: OutboxMessage::PrivateCollectionProxy).void }
      def verify_association_cutoff(collection)
        collection.claimable(:invalid)
      end

      OutboxMessage.enqueue!(topic: :example, payload: "body", aggregate: Object.new, aggregate_version: "1")
      OutboxMessage.claimable(nil)
      OutboxMessage.where(topic: "example").claimable("2026-01-15")
      OutboxMessage.claimable
      OutboxMessage.unpublished(:extra)
    RUBY

    expect(status).not_to be_success
    expect(output).to include("for argument `topic`", "for argument `aggregate`", "for argument `aggregate_version`",
                              "found `NilClass` for argument `locked_before`",
                              "found `Symbol(:invalid)` for argument `locked_before`",
                              'found `String("2026-01-15")` for argument `locked_before`',
                              "Not enough arguments", "Too many arguments")
  end
end
