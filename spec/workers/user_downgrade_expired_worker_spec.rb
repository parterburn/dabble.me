# frozen_string_literal: true

require "rails_helper"

RSpec.describe UserDowngradeExpiredWorker do
  let(:user) { create(:user, plan: "PRO Yearly PayHere") }

  before do
    user
    ActionMailer::Base.deliveries.clear
  end

  def pay(amount, date)
    create(:payment, user: user, amount: amount, date: date)
  end

  describe "a yearly plan" do
    [40, 3, 0].each do |amount|
      it "ends a year after a last payment of $#{amount}" do
        pay(amount, 380.days.ago)
        described_class.new.perform
        expect(user.reload.plan).to eq("Free")
        expect(ActionMailer::Base.deliveries.sole.subject).to eq("Your Dabble Me PRO has ended")
      end
    end

    it "goes on for a year after the last payment" do
      pay(40, 700.days.ago)
      pay(3, 340.days.ago)
      described_class.new.perform
      expect(user.reload.plan).to eq("PRO Yearly PayHere")
    end

    it "isn't extended by a renewal set to $0, as a refunded or disputed one is" do
      pay(40, 700.days.ago)
      pay(0, 340.days.ago)
      described_class.new.perform
      expect(user.reload.plan).to eq("Free")
    end

    it "isn't extended by a negative amount" do
      pay(40, 380.days.ago)
      pay(-40, 10.days.ago)
      described_class.new.perform
      expect(user.reload.plan).to eq("Free")
    end

    it "stays when there's no payment on record" do
      described_class.new.perform
      expect(user.reload.plan).to eq("PRO Yearly PayHere")
    end
  end
end
