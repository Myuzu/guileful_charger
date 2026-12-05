# typed: false

# rubocop:disable RSpec/MultipleExpectations
require "rails_helper"

RSpec.describe Money do
  around do |example|
    original = described_class.default_infinite_precision
    example.run
  ensure
    described_class.default_infinite_precision = original
  end

  it "returns rounded Integer minor units with normal precision" do
    described_class.default_infinite_precision = false
    amount = described_class.from_cents(BigDecimal("101.5"), "UAH")

    expect(amount.cents).to eq(102)
    expect(amount.cents).to be_an(Integer)
    expect(amount.fractional).to be_an(Integer)
  end

  it "returns BigDecimal with infinite precision, including for whole minor units" do
    described_class.default_infinite_precision = true

    expect(described_class.from_cents(100, "UAH").cents).to be_a(BigDecimal)
    expect(described_class.from_cents(BigDecimal("100.5"), "UAH").fractional).to eq(BigDecimal("100.5"))
  end

  it "uses currency subunits rather than assuming every currency has 100 cents" do
    described_class.default_infinite_precision = false

    expect(described_class.from_amount(1, "UAH").fractional).to eq(100)
    expect(described_class.from_amount(1, "JPY").fractional).to eq(1)
    expect(described_class.from_amount(1, "KWD").fractional).to eq(1000)
  end

  [
    [ Subscription, :amount, :amount_cents ],
    [ Invoice, :amount_total, :amount_total_cents ],
    [ Invoice, :amount_paid, :amount_paid_cents ],
    [ PaymentAttempt, :amount_attempted, :amount_attempted_cents ]
  ].each do |model, accessor, subunits|
    context "with #{model}##{accessor}" do
      subject(:record) { model.new }

      let(:writer_inputs) do
        {
          described_class.from_cents(123, "UAH") => 123,
          2 => 200,
          2.5 => 250,
          BigDecimal("3.75") => 375,
          "4.25" => 425,
          { cents: 567, 1 => "ignored" } => 567,
          { "fractional" => 678 } => 678,
          nil => 0
        }
      end

      before { described_class.default_infinite_precision = false }

      it "reads Money in the application currency from integer minor units" do
        record.public_send("#{subunits}=", 123)

        expect(record.public_send(subunits)).to be_an(Integer)
        expect(record.public_send(accessor)).to eq(described_class.from_cents(123, "UAH"))
      end

      it "returns nil when the backing attribute is nil on a new record" do
        record.public_send("#{subunits}=", nil)

        expect(record.public_send(accessor)).to be_nil
      end

      it "accepts the standard MoneyRails conversion inputs through the writer" do
        writer_inputs.each do |input, cents|
          expect(record.public_send("#{accessor}=", input)).to eq(described_class.from_cents(cents, "UAH"))
          expect(record.public_send(subunits)).to eq(cents)
        end
      end
    end
  end

  it "leaves invalid input with the MoneyRails validator" do
    invoice = Invoice.new(amount_total: "invalid amount")

    invoice.validate

    expect(invoice.errors.of_kind?(:amount_total, :not_a_number)).to be(true)
  end

  it "keeps the stored amount when the writer cannot convert a value" do
    invoice = Invoice.new(amount_total_cents: 123)

    expect(invoice.public_send(:amount_total=, Object.new)).to be_nil
    expect(invoice.amount_total_cents).to eq(123)
  end

  it "keeps MoneyRails' raw minor-unit write when a foreign currency returns nil" do
    invoice = Invoice.new
    foreign_amount = described_class.from_cents(123, "USD")

    expect(invoice.public_send(:amount_total=, foreign_amount)).to be_nil
    expect(invoice.amount_total_cents).to eq(123)
  end

  context "with infinite precision" do
    let(:invoice) { Invoice.new }
    let(:amount) { described_class.from_cents(BigDecimal("101.5"), "UAH") }

    before { described_class.default_infinite_precision = true }

    it "preserves the setter result's fractional precision independently of integer storage" do
      result = invoice.public_send(:amount_total=, amount)

      expect(result).to equal(amount)
      expect(result.fractional).to be_a(BigDecimal).and eq(BigDecimal("101.5"))
      expect(invoice.amount_total_cents).to eq(101)
      expect(invoice.amount_total.fractional).to eq(BigDecimal("101"))
    end
  end
end
