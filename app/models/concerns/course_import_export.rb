# frozen_string_literal: true

# CSV import/export for courses. A course belongs to an instructor: the importing user, or
# (optional `instructor` column) another instructor the importer may act for.
module CourseImportExport
  extend ActiveSupport::Concern
  include DataTransfer

  class_methods do
    def import_fields
      @import_fields ||= [
        DataTransfer::Field.build(:name, label: 'Name', required: true),
        DataTransfer::Field.build(:directory_path, label: 'Directory path'),
        DataTransfer::Field.build(:info, label: 'Info'),
        DataTransfer::Field.build(:private, label: 'Private'),
        DataTransfer::Field.build(:institution, label: 'Institution', external: true),
        DataTransfer::Field.build(:instructor, label: 'Instructor username', external: true)
      ]
    end

    def export_fields = import_fields

    def export_scope(user:, **)
      owners = DataTransfer.visible_owner_ids(user)
      (owners ? where(instructor_id: owners) : all).includes(:institution, :instructor).order(:id)
    end

    # Validates one row and says what to do with it, without saving anything.
    def prepare_import(row, user:, dup_action: DataTransfer::SKIP, **)
      name = row['name'].to_s
      raise DataTransfer::RowError.new('is required', field: 'name') if name.empty?

      owner = owner_for(row['instructor'], user)
      existing = find_by(name: name, instructor_id: owner.id)
      return duplicate_plan(existing, update_attributes_for(row), dup_action) if existing

      DataTransfer::Plan.new(:create, attributes: attributes_for(row, name, owner))
    end

    # Creates the course, or updates an existing one. Returns :created, :updated or :skipped.
    def create_from_import!(row, user:, **options)
      plan = prepare_import(row, user: user, **options)
      run_plan(plan) { create!(plan.data[:attributes]) }
    end

    private

    # An update only changes the columns the row provides.
    def update_attributes_for(row)
      values = DataTransfer.attributes_from_row(row, strings: %w[directory_path info], booleans: %w[private])
      values[:institution_id] = institution_id_for(row['institution'], nil) if row['institution'].present?
      values
    end

    def attributes_for(row, name, owner)
      values = DataTransfer.attributes_from_row(row, strings: %w[directory_path info], booleans: %w[private])
      values[:directory_path] ||= name.parameterize(separator: '_')
      values.merge(name: name, instructor_id: owner.id, institution_id: institution_id_for(row['institution'], owner))
    end

    # The instructor the course is created for: the importer, unless the `instructor` column
    # names someone the importer may act for.
    def owner_for(username, importer)
      return importer if username.blank?

      owner = User.find_by(username: username)
      raise DataTransfer::RowError.new("unknown instructor '#{username}'", field: 'instructor') unless owner

      allowed = DataTransfer.visible_owner_ids(importer)
      if allowed && !allowed.include?(owner.id)
        raise DataTransfer::RowError.new("you cannot import on behalf of '#{username}'", field: 'instructor')
      end

      owner
    end

    def institution_id_for(name, owner)
      if name.present?
        institution = Institution.where('LOWER(name) = ?', name.downcase).first
        return institution.id if institution

        raise DataTransfer::RowError.new("unknown institution '#{name}'", field: 'institution')
      end
      owner.institution_id ||
        raise(DataTransfer::RowError.new("is required (#{owner.username} has none)", field: 'institution'))
    end
  end

  # One CSV row per course.
  def export_rows(columns:)
    [columns.map { |key| export_value(key) }]
  end

  def export_value(key)
    case key
    when 'institution' then institution&.name
    when 'instructor' then instructor&.username
    else public_send(key)
    end
  end
end
