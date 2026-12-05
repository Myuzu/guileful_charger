# typed: false

# rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations
require "rails_helper"

RSpec.describe OutboxMessage, type: :model do
  def partition_name_for(message)
    query = <<~SQL.squish
      SELECT c.relname
      FROM outbox_messages o
      JOIN pg_class c ON c.oid = o.tableoid
      WHERE o.id = ?
    SQL
    sql = ActiveRecord::Base.sanitize_sql_array([ query, message.id ])

    ActiveRecord::Base.connection.select_value(sql)
  end

  describe ".unpublished" do
    it "returns messages that have not been published" do
      unpublished = described_class.create!(topic: "subscription.paused", payload: { event: "test" })
      described_class.create!(topic: "subscription.resumed", payload: { event: "test" }, published_at: Time.current)

      expect(described_class.unpublished).to contain_exactly(unpublished)
    end
  end

  describe ".claimable" do
    it "returns unlocked and stale locked unpublished messages" do
      unlocked = described_class.create!(topic: "subscription.paused", payload: { event: "test" })
      stale_locked = described_class.create!(topic: "subscription.resumed", payload: { event: "test" }, locked_at: 1.hour.ago)
      described_class.create!(topic: "subscription.cancelled", payload: { event: "test" }, locked_at: Time.current)

      expect(described_class.claimable(15.minutes.ago)).to contain_exactly(unlocked, stale_locked)
    end

    it "keeps the caller's filters and defers loading with an exclusive cutoff" do
      cutoff = Time.utc(2026, 1, 15, 10)
      matching = described_class.where(topic: "matching")
      relation = matching.claimable(cutoff.in_time_zone("Europe/Kyiv"))
                         .order(:id).lock("FOR UPDATE SKIP LOCKED").limit(2)

      expect(relation).to be_a(ActiveRecord::Relation)
      expect(relation).not_to be_loaded

      unlocked = matching.create!(payload: "unlocked")
      stale = matching.create!(payload: "stale", locked_at: cutoff - 1.second)
      matching.create!(payload: "equal", locked_at: cutoff)
      matching.create!(payload: "fresh", locked_at: cutoff + 1.second)
      matching.create!(payload: "published unlocked", published_at: Time.current)
      matching.create!(payload: "published stale", published_at: Time.current, locked_at: cutoff - 1.second)
      described_class.create!(topic: "other", payload: "stale", locked_at: cutoff - 1.second)

      expect(relation.to_a).to contain_exactly(unlocked, stale)
      expect(matching.claimable(cutoff)).to contain_exactly(unlocked, stale)
      expect(matching.claimable(cutoff.iso8601)).to contain_exactly(unlocked, stale)
    end

    it "retains Rails' unbounded range behavior for a nil cutoff" do
      message = described_class.create!(topic: "matching", payload: "locked", locked_at: Time.current)
      described_class.create!(topic: "matching", payload: "published", published_at: Time.current)

      expect(described_class.claimable(nil)).to contain_exactly(message)
    end
  end

  describe "database defaults and partitioning" do
    it "configures pg_partman published retention for 7 days" do
      config = ActiveRecord::Base.connection.select_one(<<~SQL.squish)
        SELECT retention, retention_keep_table, retention_keep_index, infinite_time_partitions
        FROM partman.part_config
        WHERE parent_table = 'public.outbox_messages_published'
      SQL

      expect(config).to include("retention" => "7 days",
                                "retention_keep_table" => false,
                                "retention_keep_index" => false,
                                "infinite_time_partitions" => true)
    end

    it "creates a default published partition as a safety net" do
      partition_names = ActiveRecord::Base.connection.select_values(<<~SQL.squish)
        SELECT child.relname
        FROM pg_inherits
        JOIN pg_class parent ON parent.oid = pg_inherits.inhparent
        JOIN pg_class child ON child.oid = pg_inherits.inhrelid
        WHERE parent.relname = 'outbox_messages_published'
      SQL

      expect(partition_names).to include("outbox_messages_published_default")
    end

    it "uses PostgreSQL uuidv7 IDs whose timestamps can be extracted" do
      message = described_class.create!(topic: "subscription.paused", payload: { event: "test" })
      extracted_timestamp = ActiveRecord::Base.connection.select_value(
        ActiveRecord::Base.sanitize_sql_array([ "SELECT uuid_extract_timestamp(?)", message.id ])
      )

      expect(message.id.split("-").third.first).to eq("7")
      expect(extracted_timestamp).to be_present
    end

    it "omits created_at because creation time comes from uuid_extract_timestamp(id)" do
      expect(described_class.column_names).not_to include("created_at")
    end

    it "stores unpublished rows in the unpublished partition" do
      message = described_class.create!(topic: "subscription.paused", payload: { event: "test" })

      expect(partition_name_for(message)).to eq("outbox_messages_unpublished")
    end

    it "moves rows to a published partition when published_at is set" do
      message = described_class.create!(topic: "subscription.paused", payload: { event: "test" })

      message.update!(published_at: Time.current)

      expect(partition_name_for(message)).to start_with("outbox_messages_published")
    end
  end

  describe ".enqueue!" do
    it "creates an unpublished outbox message for an aggregate" do
      subscription = create(:subscription)

      message = described_class.enqueue!(topic:             "subscription.paused",
                                         payload:           subscription.lifecycle_payload(reason: "pause"),
                                         aggregate:         subscription,
                                         aggregate_version: subscription.state_version)

      expect(message).to be_persisted
      expect(message.topic).to eq("subscription.paused")
      expect(message.aggregate_type).to eq("Subscription")
      expect(message.aggregate_id).to eq(subscription.id)
      expect(message.aggregate_version).to eq(subscription.state_version)
      expect(message.published_at).to be_nil
    end

    it "passes heterogeneous payload values through Rails JSON serialization" do
      custom_value = Class.new do
        def as_json(*) = { status: :ready }
      end.new
      message = described_class.enqueue!(topic: "example", payload: { event: "ready", "body" => { 7 => [ nil, false, custom_value ] } })

      expect(message.reload).to have_attributes(payload: { "event" => "ready", "body" => { "7" => [ nil, false, { "status" => "ready" } ] } },
                                               aggregate_type: nil, aggregate_id: nil, aggregate_version: nil)
    end

    it "round-trips nonempty top-level arrays and scalar JSON values" do
      array = described_class.enqueue!(topic: "example", payload: [ true, nil, { key: "value" } ])
      scalar = described_class.enqueue!(topic: "example", payload: 42)

      expect(array.reload.payload).to eq([ true, nil, { "key" => "value" } ])
      expect(scalar.reload.payload).to eq(42)
    end

    it "lets Rails coerce metadata supplied by untyped callers and accepts aggregate objects with an id" do
      aggregate_class = Struct.new(:id)
      stub_const("OutboxAggregate", aggregate_class)
      aggregate = aggregate_class.new(SecureRandom.uuid)
      subclass = Class.new(described_class)
      message = subclass.enqueue!(topic: 123, payload: "body", aggregate: aggregate, aggregate_version: "7")

      expect(message).to be_an_instance_of(subclass)
      expect(message.reload).to have_attributes(topic: "123", payload: "body", aggregate_type: "OutboxAggregate",
                                               aggregate_id: aggregate.id, aggregate_version: 7)
    end

    it "retains Rails' presence validation for a blank topic and payload" do
      expect { described_class.enqueue!(topic: "", payload: nil) }.to raise_error(ActiveRecord::RecordInvalid) do |error|
        expect(error.record.errors.of_kind?(:topic, :blank)).to be(true)
        expect(error.record.errors.of_kind?(:payload, :blank)).to be(true)
      end
    end
  end
end
