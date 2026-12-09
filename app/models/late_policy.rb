# frozen_string_literal: true

# Late-penalty policy for an assignment (see the late_policies table and
# PenaltyHelper). Restored so the penalty calculation path in
# PenaltyHelper#penalty_for / GradesHelper has a model to load.
class LatePolicy < ApplicationRecord
  belongs_to :instructor, class_name: 'User'
end