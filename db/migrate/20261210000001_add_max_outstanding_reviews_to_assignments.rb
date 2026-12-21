# frozen_string_literal: true

# Caps how many requested-but-unfinished reviews a student may hold; 0 means no cap.
class AddMaxOutstandingReviewsToAssignments < ActiveRecord::Migration[8.0]
  def change
    add_column :assignments, :max_outstanding_reviews, :integer, default: 2, null: false
  end
end
