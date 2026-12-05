# typed: strict

class OutboxMessage < ApplicationRecord
  extend T::Sig

  self.primary_key = :id

  validates :topic, presence: true
  validates :payload, presence: true

  scope :unpublished, -> { where(published_at: nil) }
  scope :claimable, ->(locked_before) {
    unpublished.where(locked_at: nil).or(unpublished.where(locked_at: ...locked_before))
  }

  # Rails handles serialization and coercion. Untyped callers can supply any aggregate with an id.
  sig do
    params(topic: String, payload: T.anything, aggregate: T.nilable(ActiveRecord::Base), aggregate_version: T.nilable(Integer))
      .returns(T.attached_class).checked(:never)
  end
  def self.enqueue!(topic:, payload:, aggregate: nil, aggregate_version: nil)
    message = create!(topic:             topic,
                      payload:           payload,
                      aggregate_type:    aggregate&.class&.name,
                      aggregate_id:      aggregate&.id,
                      aggregate_version: aggregate_version)
    # Active Record creates an instance of the receiver, even though the generated RBI names OutboxMessage.
    T.cast(message, T.attached_class)
  end
end
