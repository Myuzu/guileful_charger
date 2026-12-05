# typed: strict

# MoneyRails defines these accessors at runtime. An unset backing attribute
# can give a nil reader, and a failed conversion can give a nil writer result.
class Subscription
  extend T::Sig

  sig { returns(T.nilable(::Money)) }
  def amount; end

  sig do
    params(value: T.nilable(T.any(::Money, ::Numeric, ::String, T::Hash[T.anything, T.anything])))
      .returns(T.nilable(::Money))
  end
  def amount=(value); end
end

class Invoice
  extend T::Sig

  sig { returns(T.nilable(::Money)) }
  def amount_total; end

  sig do
    params(value: T.nilable(T.any(::Money, ::Numeric, ::String, T::Hash[T.anything, T.anything])))
      .returns(T.nilable(::Money))
  end
  def amount_total=(value); end

  sig { returns(T.nilable(::Money)) }
  def amount_paid; end

  sig do
    params(value: T.nilable(T.any(::Money, ::Numeric, ::String, T::Hash[T.anything, T.anything])))
      .returns(T.nilable(::Money))
  end
  def amount_paid=(value); end
end

class PaymentAttempt
  extend T::Sig

  sig { returns(T.nilable(::Money)) }
  def amount_attempted; end

  sig do
    params(value: T.nilable(T.any(::Money, ::Numeric, ::String, T::Hash[T.anything, T.anything])))
      .returns(T.nilable(::Money))
  end
  def amount_attempted=(value); end
end
