# frozen_string_literal: true

# What every importable/exportable entity says about *who* may use it. The entity mixins
# (UserImportExport, TeamImportExport, ...) include this and only override what differs.
module Transferable
  extend ActiveSupport::Concern

  class_methods do
    # The assignment or course the records go into, or nil when they belong to the importer.
    def import_destination_model = nil

    # Request parameter that names the destination, e.g. :assignment_id.
    def import_destination_param
      :"#{import_destination_model.model_name.singular}_id"
    end

    # Entities without a destination are open to this role and above.
    def import_min_role = 'Instructor'

    # Teaching assistants may read a course's data but not import into it.
    def import_allowed?(user:, destination: nil)
      policy = AccessPolicy.new(user)
      return false if destination.is_a?(Course) && policy.teaching_assistant?

      transfer_allowed?(policy, destination)
    end

    def export_allowed?(user:, destination: nil)
      transfer_allowed?(AccessPolicy.new(user), destination)
    end

    private

    # No destination: a minimum role is enough. With one: the user must manage it.
    def transfer_allowed?(policy, destination)
      return policy.at_least?(import_min_role) if import_destination_model.nil?

      policy.can_transfer?(destination)
    end
  end
end
