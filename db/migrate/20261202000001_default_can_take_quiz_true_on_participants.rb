# frozen_string_literal: true

# Legacy Expertiza defaults participants.can_take_quiz to true; the reimplementation left it NULL.
class DefaultCanTakeQuizTrueOnParticipants < ActiveRecord::Migration[8.0]
  def up
    change_column_default :participants, :can_take_quiz, from: nil, to: true
    execute 'UPDATE participants SET can_take_quiz = TRUE WHERE can_take_quiz IS NULL'
  end

  def down
    change_column_default :participants, :can_take_quiz, from: true, to: nil
  end
end
