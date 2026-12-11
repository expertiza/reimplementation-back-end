# Inspect duplicate enrollments before deploying this index. The query below is read-only.
class AddUniqueIndexToParticipants < ActiveRecord::Migration[8.0]
  DUPLICATE_ENROLLMENTS = <<~SQL.squish
    SELECT user_id, parent_id, type, COUNT(*) AS enrollments
    FROM participants
    GROUP BY user_id, parent_id, type
    HAVING COUNT(*) > 1
  SQL

  def up
    if select_one("#{DUPLICATE_ENROLLMENTS} LIMIT 1")
      raise ActiveRecord::MigrationError, "Resolve duplicate enrollments before retrying: #{DUPLICATE_ENROLLMENTS}"
    end

    add_index :participants, %i[user_id parent_id type], unique: true, name: 'index_participants_on_user_parent_type'
  end

  def down
    remove_index :participants, name: 'index_participants_on_user_parent_type'
  end
end
