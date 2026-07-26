require "rails_helper"

# Covers the Do Not Disturb toggler and the delivery-card snooze (G7, plan §9.5).
RSpec.describe Bot::Dispatcher, "Do Not Disturb (G7)" do
  let(:client) { double("TelegramClient") } # rubocop:disable RSpec/VerifiedDoubles
  let(:user) { create(:user, telegram_chat_id: 111, timezone: "Europe/London") }
  let(:dispatcher) { described_class.new(client: client) }

  before do
    allow(User).to receive(:find_or_create_from_update!).and_return(user)
    allow(client).to receive(:send_message)
    allow(client).to receive(:edit_message_text)
    allow(client).to receive(:answer_callback_query)
    allow(QuoteScheduler).to receive(:schedule_for)
  end

  def update(text: nil, callback_data: nil, callback_query_id: nil, chat_id: 111, from_id: 111, message_id: 42)
    Bot::UpdateParser::ParsedUpdate.new(
      chat_id: chat_id, from_id: from_id, first_name: "Tester", language_code: "en",
      text: text, callback_data: callback_data, callback_query_id: callback_query_id, message_id: message_id
    )
  end

  describe "/dnd toggler" do
    it "shows all seven weekdays with toggle callbacks" do
      dispatcher.dispatch(update(text: "/dnd"))
      expect(client).to have_received(:send_message) do |args|
        expect(args[:text]).to include("Do Not Disturb")
        cbs = args[:reply_markup][:inline_keyboard].flatten.map { |b| b[:callback_data] }
        expect(cbs).to contain_exactly(*(0..6).map { |d| "dnd:wd:#{d}" })
      end
    end

    it "is reachable from the settings button (set:dnd)" do
      dispatcher.dispatch(update(callback_data: "set:dnd", callback_query_id: "c1"))
      expect(client).to have_received(:send_message).with(hash_including(text: a_string_including("Do Not Disturb")))
    end

    it "silences a weekday on tap and confirms with a toast" do
      dispatcher.dispatch(update(callback_data: "dnd:wd:6", callback_query_id: "c1")) # Saturday
      expect(user.reload.dnd_on?(6)).to be true
      expect(client).to have_received(:answer_callback_query).with(hash_including(text: a_string_including("Sat")))
      expect(client).to have_received(:edit_message_text) # re-renders in place
    end

    it "re-enables a weekday on a second tap" do
      user.update!(dnd_weekdays: "6")
      dispatcher.dispatch(update(callback_data: "dnd:wd:6", callback_query_id: "c1"))
      expect(user.reload.dnd_on?(6)).to be false
      expect(client).to have_received(:answer_callback_query).with(hash_including(text: a_string_including("back on")))
    end

    it "summarizes the currently silenced days" do
      user.update!(dnd_weekdays: "0,6")
      dispatcher.dispatch(update(text: "/dnd"))
      expect(client).to have_received(:send_message).with(hash_including(text: a_string_including("Sat, Sun")))
    end
  end

  describe "snooze from the delivery card (dnd:today:<schedule_id>)" do
    let!(:schedule) { create(:delivery_schedule, user: user, hour: 9, minute: 0) }

    it "sets snooze_until to the next run's date and toasts" do
      allow(QuoteScheduler).to receive(:next_run_time).and_return(Time.current + 1.day)
      dispatcher.dispatch(update(callback_data: "dnd:today:#{schedule.id}", callback_query_id: "c1"))
      expect(schedule.reload.snooze_until).to eq((Time.current + 1.day).to_date)
      expect(client).to have_received(:answer_callback_query).with(hash_including(text: a_string_including("Skipping")))
    end

    it "ignores a snooze for another user's schedule" do
      other = create(:user, telegram_chat_id: 222, timezone: "Europe/London")
      other_sched = create(:delivery_schedule, user: other, hour: 8, minute: 0)
      dispatcher.dispatch(update(callback_data: "dnd:today:#{other_sched.id}", callback_query_id: "c1"))
      expect(other_sched.reload.snooze_until).to be_nil
      expect(client).to have_received(:answer_callback_query).with(hash_including(text: a_string_including("gone")))
    end
  end
end
