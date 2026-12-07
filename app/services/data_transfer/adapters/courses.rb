# frozen_string_literal: true

module DataTransfer
  module Adapters
    class Courses < Base
      include Visibility

      def fields
        @fields ||= [
          Field.build(:name, label: 'Name', required: true),
          Field.build(:directory_path, label: 'Directory path'),
          Field.build(:info, label: 'Info'),
          Field.build(:private, label: 'Private'),
          Field.build(:institution, label: 'Institution', external: true),
          Field.build(:instructor, label: 'Instructor username', external: true)
        ]
      end

      def available_duplicate_actions = [SKIP, UPDATE]

      def prepare_import(_rows)
        @institutions = Institution.all.index_by { |i| i.name.to_s.downcase }
      end

      def import_row(attrs, dup_action: SKIP)
        name = attrs['name'].to_s
        raise RowError.new('is required', field: 'name') if name.empty?

        owner = resolve_owner(attrs['instructor'])
        values = coerce(attrs, strings: %w[directory_path info], booleans: %w[private])
        if attrs['institution'].present?
          inst = @institutions[attrs['institution'].downcase]
          raise RowError.new("unknown institution '#{attrs['institution']}'", field: 'institution') unless inst

          values[:institution_id] = inst.id
        end

        persist(Course.find_by(name: name, instructor_id: owner.id), values, dup_action) do
          values[:directory_path] ||= name.parameterize(separator: '_')
          values[:institution_id] ||= owner.institution_id
          unless values[:institution_id]
            raise RowError.new("is required (#{owner.username} has none)", field: 'institution')
          end

          Course.new(values.merge(name: name, instructor_id: owner.id))
        end
      end

      def export_scope = visible_courses.includes(:institution, :instructor).order(:id)

      def export_value(course, key)
        case key
        when 'institution' then course.institution&.name
        when 'instructor' then course.instructor&.username
        else course.public_send(key)
        end
      end
    end
  end
end
