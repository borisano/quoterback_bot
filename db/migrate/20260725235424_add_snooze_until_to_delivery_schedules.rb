class AddSnoozeUntilToDeliverySchedules < ActiveRecord::Migration[8.1]
  def change
    add_column :delivery_schedules, :snooze_until, :date
  end
end
