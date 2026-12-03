# Enforces "a user is enrolled at most once per assignment/course" at the database
# level so bulk imports and concurrent requests cannot create duplicate enrollments.
class AddUniqueIndexToParticipants < ActiveRecord::Migration[8.0]
  DUPLICATE_PAIRS = <<~SQL.squish
    SELECT d.id AS dup_id, k.keep_id
    FROM participants d
    JOIN (
      SELECT user_id, parent_id, type, MIN(id) AS keep_id
      FROM participants
      GROUP BY user_id, parent_id, type
      HAVING COUNT(*) > 1
    ) k ON k.user_id = d.user_id AND k.parent_id = d.parent_id AND k.type = d.type
    WHERE d.id <> k.keep_id
  SQL

  def up
    # Collapse existing duplicates onto the oldest row, re-pointing references first.
    execute "UPDATE teams_participants tp JOIN (#{DUPLICATE_PAIRS}) p ON tp.participant_id = p.dup_id " \
            "SET tp.participant_id = p.keep_id"
    execute "UPDATE invitations i JOIN (#{DUPLICATE_PAIRS}) p ON i.from_id = p.dup_id SET i.from_id = p.keep_id"
    execute "UPDATE invitations i JOIN (#{DUPLICATE_PAIRS}) p ON i.to_id = p.dup_id SET i.to_id = p.keep_id"
    execute "UPDATE join_team_requests j JOIN (#{DUPLICATE_PAIRS}) p ON j.participant_id = p.dup_id " \
            "SET j.participant_id = p.keep_id"
    execute "UPDATE response_maps r JOIN (#{DUPLICATE_PAIRS}) p ON r.reviewer_id = p.dup_id " \
            "SET r.reviewer_id = p.keep_id"
    execute "UPDATE response_maps r JOIN (#{DUPLICATE_PAIRS}) p ON r.reviewee_id = p.dup_id " \
            "SET r.reviewee_id = p.keep_id"
    # review_grades.participant_id is unique; drop the duplicate's grade rather than collide.
    execute "DELETE rg FROM review_grades rg JOIN (#{DUPLICATE_PAIRS}) p ON rg.participant_id = p.dup_id"
    execute "DELETE FROM participants WHERE id IN (SELECT dup_id FROM (#{DUPLICATE_PAIRS}) x)"

    add_index :participants, %i[user_id parent_id type], unique: true,
                                                         name: 'index_participants_on_user_parent_type'
  end

  def down
    remove_index :participants, name: 'index_participants_on_user_parent_type'
  end
end
