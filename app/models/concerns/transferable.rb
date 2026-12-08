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

    # What an import may do with a row that matches an existing record. First is the default.
    def import_duplicate_actions = [DataTransfer::SKIP, DataTransfer::UPDATE]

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

    # What a row that matches +existing+ means: nothing (skip) or an update.
    def duplicate_plan(existing, attributes, dup_action, **extra)
      return DataTransfer::Plan.new(:skip) unless dup_action == DataTransfer::UPDATE

      DataTransfer::Plan.new(:update, record: existing, attributes: attributes, **extra)
    end

    # Carries out a plan: skip, update the matched record, or run the block that creates one.
    # The block may return :skipped when it found nothing to create.
    def run_plan(plan)
      case plan.action
      when :skip then :skipped
      when :update then update_record!(plan.data[:record], plan.data[:attributes])
      else yield == :skipped ? :skipped : :created
      end
    end

    # Saves only when something actually changed. Returns :updated or :skipped.
    def update_record!(record, attributes)
      record.assign_attributes(attributes)
      return :skipped unless record.changed?

      record.save!
      :updated
    end

    # No destination: a minimum role is enough. With one: the user must manage it.
    def transfer_allowed?(policy, destination)
      return policy.at_least?(import_min_role) if import_destination_model.nil?

      policy.can_transfer?(destination)
    end
  end
end
