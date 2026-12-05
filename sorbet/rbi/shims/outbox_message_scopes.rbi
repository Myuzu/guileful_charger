# typed: strict

class OutboxMessage
  # The scopes run on Rails relations. Tapioca's model-specific classes exist only in RBIs.
  module OutboxRelationScopes
    sig { returns(PrivateRelation) }
    def unpublished; end

    sig { params(locked_before: T.any(Time, ActiveSupport::TimeWithZone)).returns(PrivateRelation) }
    def claimable(locked_before); end
  end

  module OutboxAssociationScopes
    sig { returns(PrivateAssociationRelation) }
    def unpublished; end

    sig { params(locked_before: T.any(Time, ActiveSupport::TimeWithZone)).returns(PrivateAssociationRelation) }
    def claimable(locked_before); end
  end

  extend OutboxRelationScopes

  class PrivateRelation
    include OutboxRelationScopes
  end

  class PrivateAssociationRelation
    include OutboxAssociationScopes
  end

  class PrivateCollectionProxy
    include OutboxAssociationScopes
  end
end
