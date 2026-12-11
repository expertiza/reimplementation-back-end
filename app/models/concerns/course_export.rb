# frozen_string_literal: true

# CSV export for courses visible to the requesting instructor or administrator.
module CourseExport
  extend ActiveSupport::Concern
  include DataTransfer

  class_methods do
    # Columns offered by the course export dialog, including values from associated records.
    def export_fields
      @export_fields ||= [
        DataTransfer::Field.build(:name, required: true),
        *%w[directory_path info private].map { |key| DataTransfer::Field.build(key) },
        DataTransfer::Field.build(:institution, external: true),
        DataTransfer::Field.build(:instructor, external: true)
      ]
    end

    # Load visible courses in ID order with the associations needed to render each row.
    def records_for_export(user:, **)
      owners = DataTransfer.visible_owner_ids(user)
      (owners ? where(instructor_id: owners) : all).includes(:institution, :instructor).order(:id)
    end
  end

  # The CSV identifies an institution by name and an instructor by username.
  def export_value(key)
    case key
    when 'institution' then institution&.name
    when 'instructor' then instructor&.username
    else public_send(key)
    end
  end
end
