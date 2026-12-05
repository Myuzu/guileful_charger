# typed: false

# The inline Ruby snippets are input to the checker subprocess.
# rubocop:disable RSpec/ExampleLength
require "spec_helper"
require "open3"

RSpec.describe "MoneyRails model interfaces" do # rubocop:disable RSpec/DescribeClass
  def typecheck(source)
    root = File.expand_path("../../..", __dir__)
    Open3.capture2e(RbConfig.ruby, Gem.bin_path("sorbet", "srb"), "tc", "-e", source, chdir: root)
  end

  it "types the four Money readers and accepts the standard MoneyRails writer inputs" do
    output, status = typecheck(<<~RUBY)
      # typed: strict
      customer = Customer.new
      subscription = Subscription.new
      invoice = Invoice.new
      attempt = PaymentAttempt.new

      T.assert_type!(customer.subscriptions.first, T.nilable(Subscription))
      T.assert_type!(customer.invoices.first, T.nilable(Invoice))
      T.assert_type!(subscription.amount, T.nilable(Money))
      T.assert_type!(invoice.amount_total, T.nilable(Money))
      T.assert_type!(invoice.amount_paid, T.nilable(Money))
      T.assert_type!(attempt.amount_attempted, T.nilable(Money))
      T.assert_type!(invoice.amount_total_cents, Integer)
      if (amount = invoice.amount_total)
        T.assert_type!(amount.fractional, T.any(Integer, BigDecimal))
      end

      subscription.amount = Money.new(123)
      invoice.amount_total = "3.75"
      invoice.amount_paid = BigDecimal("1.20")
      attempt.amount_attempted = nil
      raw_amount = T.let({ cents: 123, 1 => "ignored" }, T::Hash[T.any(Symbol, Integer), T.anything])
      invoice.amount_total = raw_amount
      attempt.amount_attempted = { "fractional" => 456 }
    RUBY

    expect(status).to be_success, output
  end

  it "rejects unsupported writer inputs and using a Money reader without checking for nil" do
    output, status = typecheck(<<~RUBY)
      # typed: strict
      Subscription.new.amount = Object.new
      Invoice.new.amount_total = Object.new
      Invoice.new.amount_paid = Object.new
      PaymentAttempt.new.amount_attempted = Object.new
      Subscription.new.amount.fractional
    RUBY

    aggregate_failures do
      expect(status).not_to be_success
      expect(output.scan("Assigning a value to `value` that does not match expected type").size).to eq(4), output
      expect(output).to include("`NilClass` component")
    end
  end
end
