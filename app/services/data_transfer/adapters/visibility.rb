# frozen_string_literal: true

module DataTransfer
  module Adapters
    # Which instructor-owned records the importing user may see or act for.
    # Included only by adapters that deal with owned records (users, courses,
    # questionnaires). Expects +current_user+ from the including adapter.
    module Visibility
      private

      def super_admin? = current_user.role.name == 'Super Administrator'
      def admin? = current_user.role.all_privileges_of?(Role.find_by(name: 'Administrator'))

      # Ids of the instructors whose records the current user may see (nil = everyone).
      def visible_owner_ids
        return nil if super_admin?

        admin? ? current_user.self_and_descendant_ids : [current_user.id]
      end

      def visible_courses
        ids = visible_owner_ids
        ids ? Course.where(instructor_id: ids) : Course.all
      end

      # Resolves the optional `instructor` column to a user the importer may act for.
      def resolve_owner(username)
        return current_user if username.blank?

        owner = User.find_by(username: username)
        raise RowError.new("unknown instructor '#{username}'", field: 'instructor') unless owner

        ids = visible_owner_ids
        if ids && !ids.include?(owner.id)
          raise RowError.new("you cannot import on behalf of '#{username}'", field: 'instructor')
        end

        owner
      end
    end
  end
end
