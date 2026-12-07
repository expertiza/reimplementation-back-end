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

  PARTICIPANT_REVIEWEE_MAPS = %w[TeammateReviewResponseMap FeedbackResponseMap QuizResponseMap]
                              .map { |t| "'#{t}'" }.join(', ').freeze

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
    # Only these map types store a participant id in reviewee_id; review, survey and
    # bookmark maps store a team/deployment/bookmark id that must not be touched.
    execute "UPDATE response_maps r JOIN (#{DUPLICATE_PAIRS}) p ON r.reviewee_id = p.dup_id " \
            "SET r.reviewee_id = p.keep_id WHERE r.type IN (#{PARTICIPANT_REVIEWEE_MAPS})"
    merge_review_grades
    execute "DELETE FROM participants WHERE id IN (SELECT dup_id FROM (#{DUPLICATE_PAIRS}) x)"

    add_index :participants, %i[user_id parent_id type], unique: true,
                                                         name: 'index_participants_on_user_parent_type'
  end

  # review_grades.participant_id is unique. A duplicate's grade moves to the kept
  # participant when that one has none; otherwise the kept participant's grade wins.
  def merge_review_grades
    select_rows("SELECT dup_id, keep_id FROM (#{DUPLICATE_PAIRS}) x").each do |dup_id, keep_id|
      kept_has_grade = select_value("SELECT 1 FROM review_grades WHERE participant_id = #{keep_id.to_i} LIMIT 1")
      if kept_has_grade
        execute "DELETE FROM review_grades WHERE participant_id = #{dup_id.to_i}"
      else
        execute "UPDATE review_grades SET participant_id = #{keep_id.to_i} WHERE participant_id = #{dup_id.to_i}"
      end
    end
  end

  def down
    remove_index :participants, name: 'index_participants_on_user_parent_type'
  end
end
