# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'DataTransfer with AssignmentRoster' do
  let(:assignment) { create(:assignment) }
  let(:adapter) { DataTransfer::Adapters::AssignmentRoster.new(assignment) }
  let!(:alice) { create(:user, username: 'alice') }
  let!(:bob) { create(:user, username: 'bob') }

  def import(csv, **opts)
    DataTransfer::Importer.new(adapter: adapter, io: StringIO.new(csv), **opts).call
  end

  describe DataTransfer::Importer do
    it 'enrolls users listed by username' do
      result = import("username\nalice\nbob\n")

      expect(result).to have_attributes(committed: true, created: 2, skipped: 0, errors: [])
      expect(AssignmentParticipant.where(parent_id: assignment.id).count).to eq(2)
    end

    it 'skips existing enrollments, so repeated imports create no duplicates' do
      import("username\nalice\n")

      expect { @again = import("username\nalice\nbob\n") }
        .to change { AssignmentParticipant.where(parent_id: assignment.id).count }.by(1)
      expect(@again).to have_attributes(created: 1, skipped: 1)
      expect(import("username\nalice\nbob\n")).to have_attributes(created: 0, skipped: 2)
    end

    it 'treats a repeated username within one file as skipped' do
      expect(import("username\nalice\nALICE\n")).to have_attributes(created: 1, skipped: 1)
    end

    it 'reports unknown usernames by row and rolls back the whole batch by default' do
      result = import("username\nalice\nnobody\nbob\n")

      expect(result.committed).to be false
      expect(result.created).to eq(0)
      expect(result.errors).to contain_exactly(
        a_hash_including(row: 3, field: 'username', message: "unknown username 'nobody'")
      )
      expect(AssignmentParticipant.where(parent_id: assignment.id)).to be_empty
    end

    it 'keeps valid rows when on_error is skip' do
      result = import("username\nalice\nnobody\n", on_error: :skip)

      expect(result).to have_attributes(committed: true, created: 1)
      expect(result.errors.size).to eq(1)
      expect(AssignmentParticipant.where(parent_id: assignment.id).count).to eq(1)
    end

    it 'validates without writing during a validation-only run' do
      result = import("username\nalice\nnobody\n", validate_only: true)

      expect(result).to have_attributes(committed: false, validate_only: true, created: 1)
      expect(result.errors.size).to eq(1)
      expect(AssignmentParticipant.where(parent_id: assignment.id)).to be_empty
    end

    it 'accepts header aliases, a BOM, whitespace and case-insensitive usernames' do
      result = import("﻿User Name , Extra\n  ALICE , x\n")

      expect(result).to have_attributes(created: 1, ignored_columns: ['Extra'])
    end

    it 'applies optional handle and permission columns' do
      import("username,handle,can_submit,can_review\nalice,ali,false,yes\n")

      participant = AssignmentParticipant.find_by(user_id: alice.id)
      expect(participant).to have_attributes(handle: 'ali', can_submit: false, can_review: true)
    end

    it 'rejects invalid boolean values per row' do
      result = import("username,can_submit\nalice,maybe\n")

      expect(result.errors).to contain_exactly(a_hash_including(row: 2, field: 'can_submit'))
      expect(result.committed).to be false
    end

    it 'reports a missing required column' do
      result = import("email\nalice@example.com\n")

      expect(result.committed).to be false
      expect(result.errors.first).to include(field: 'username', row: nil)
    end

    it 'reports a blank username' do
      result = import("username,handle\n,x\n", on_error: :skip)
      expect(result.errors).to contain_exactly(a_hash_including(row: 2, message: 'is required'))
    end

    it 'raises FileError for malformed CSV, oversized files and bad encoding' do
      expect { import("username\n\"unterminated\n") }.to raise_error(DataTransfer::FileError, /Malformed/)
      expect do
        import('a' * (DataTransfer::Importer::MAX_BYTES + 1))
      end.to raise_error(DataTransfer::FileError, /too large/)
      expect { import("username\n\xFF\n".b) }.to raise_error(DataTransfer::FileError, /UTF-8/)
    end

    it 'enforces the row limit' do
      stub_const('DataTransfer::Importer::MAX_ROWS', 1)
      expect { import("username\nalice\nbob\n") }.to raise_error(DataTransfer::FileError, /Too many rows/)
    end

    it 'maps columns by ordered_fields when the file has no header row' do
      result = import("alice,ali,false\nbob,,true\n", use_headers: false,
                                                      ordered_fields: ['username', 'handle', 'can_submit'])

      expect(result).to have_attributes(created: 2, errors: [])
      expect(AssignmentParticipant.find_by(user_id: alice.id)).to have_attributes(handle: 'ali', can_submit: false)
    end

    it 'reports row numbers from line 1 when there is no header row' do
      result = import("alice\nghost\n", use_headers: false, ordered_fields: ['username'], on_error: :skip)
      expect(result.errors).to contain_exactly(a_hash_including(row: 2))
    end

    it 'ignores blank ordered_fields entries and rejects unknown or repeated ones' do
      expect(import("alice,junk\n", use_headers: false,
                                    ordered_fields: ['username', ''])).to have_attributes(created: 1)
      expect do
        import("alice\n", use_headers: false,
                          ordered_fields: ['nope'])
      end.to raise_error(DataTransfer::FileError, /Unknown field/)
      expect { import("alice,bob\n", use_headers: false, ordered_fields: %w[username username]) }
        .to raise_error(DataTransfer::FileError, /more than one/)
      expect { import("alice\n", use_headers: false) }.to raise_error(ArgumentError, /ordered_fields/)
    end

    it 'updates existing participants only with UpdateExistingRecordAction' do
      import("username,can_submit\nalice,true\n")

      skipped = import("username,can_submit\nalice,false\n")
      expect(skipped).to have_attributes(updated: 0, skipped: 1)
      expect(AssignmentParticipant.find_by(user_id: alice.id).can_submit).to be true

      updated = import("username,can_submit\nalice,false\n", dup_action: 'UpdateExistingRecordAction')
      expect(updated).to have_attributes(updated: 1, skipped: 0, created: 0)
      expect(AssignmentParticipant.find_by(user_id: alice.id).can_submit).to be false
    end

    it 'rejects an unknown dup_action' do
      expect do
        import("username\nalice\n", dup_action: 'DeleteEverything')
      end.to raise_error(ArgumentError, /duplicate action/)
    end

    it 'rejects an invalid on_error value' do
      expect { import("username\nalice\n", on_error: :explode) }.to raise_error(ArgumentError)
    end
  end

  describe 'creating missing users' do
    let!(:student_role) { Role.find_or_create_by!(name: 'Student') }
    let(:csv) { "username,name,email\nnewbie,New Person,newbie@example.com\nalice,Ignored Name,ignored@example.com\n" }

    before { adapter.create_missing_users = true }

    it 'creates a student account and enrolls it, leaving existing users untouched' do
      result = import(csv)

      expect(result).to have_attributes(committed: true, created: 2, users_created: 1, errors: [])
      user = User.find_by!(username: 'newbie')
      expect(user).to have_attributes(name: 'New Person', email: 'newbie@example.com', role: student_role,
                                      parent_id: assignment.instructor_id)
      expect(user.authenticate('')).to be false
      expect(AssignmentParticipant.where(parent_id: assignment.id, user_id: user.id)).to exist
      expect(alice.reload.name).not_to eq('Ignored Name')
    end

    it 'is idempotent: a second import creates no users or enrollments' do
      import(csv)

      expect { @again = import(csv) }.not_to change(User, :count)
      expect(@again).to have_attributes(created: 0, skipped: 2, users_created: 0)
    end

    it 'requires name and email for a new username' do
      result = import("username,name\nnewbie,New Person\n", on_error: :skip)

      expect(result.errors).to contain_exactly(a_hash_including(row: 2, field: 'email'))
      expect(User.find_by(username: 'newbie')).to be_nil
    end

    it 'rejects an email that already belongs to another account' do
      result = import("username,name,email\nnewbie,New Person,#{alice.email}\n")

      expect(result.errors).to contain_exactly(a_hash_including(row: 2, field: 'email'))
    end

    it 'reports invalid emails and rolls the whole batch back' do
      result = import("username,name,email\nnewbie,New Person,newbie@example.com\nother,Other,not-an-email\n")

      expect(result).to have_attributes(committed: false, users_created: 0)
      expect(User.where(username: %w[newbie other])).to be_empty
    end

    it 'does not create an account when the row fails after validation (bad permission value)' do
      result = import("username,name,email,can_submit\nnewbie,New Person,newbie@example.com,maybe\n", on_error: :skip)

      expect(result.errors).to contain_exactly(a_hash_including(field: 'can_submit'))
      expect(User.find_by(username: 'newbie')).to be_nil
    end

    it 'creates nothing on a validation-only run' do
      result = import(csv, validate_only: true)

      expect(result).to have_attributes(validate_only: true, users_created: 1, committed: false)
      expect(User.find_by(username: 'newbie')).to be_nil
    end

    it 'does nothing special unless enabled' do
      adapter.create_missing_users = false
      result = import(csv, on_error: :skip)

      expect(result.errors).to contain_exactly(a_hash_including(row: 2, message: "unknown username 'newbie'"))
    end
  end

  describe 'metadata' do
    it 'groups fields for the frontend modals' do
      expect(adapter.import_metadata).to eq(
        mandatory_fields: ['username'],
        optional_fields: %w[handle can_submit can_review can_take_quiz can_mentor],
        external_fields: %w[name email role parent email_on_review email_on_submission institution],
        available_actions_on_dup: %w[SkipRecordAction UpdateExistingRecordAction],
        supports_user_creation: true
      )
      expect(adapter.export_metadata).to include(mandatory_fields: ['username'],
                                                 external_fields: %w[name email role parent email_on_review
                                                                     email_on_submission institution])
    end
  end

  describe DataTransfer::Exporter do
    before { import("username,handle\nalice,ali\nbob,bob\n") }

    it 'exports all exportable fields by default' do
      rows = CSV.parse(described_class.new(adapter: adapter).to_csv, headers: true)

      expected = %w[username name email role parent email_on_review email_on_submission institution
                    handle can_submit can_review can_take_quiz can_mentor]
      expect(rows.headers).to eq(expected)
      expect(rows.map { |r| r['username'] }).to eq(%w[alice bob])
    end

    it 'honours column selection and order' do
      csv = described_class.new(adapter: adapter, columns: %w[handle username]).to_csv
      expect(csv.lines.first.strip).to eq('handle,username')
    end

    it 'rejects unknown columns' do
      expect { described_class.new(adapter: adapter, columns: %w[nope]) }.to raise_error(ArgumentError, /nope/)
    end

    it 'neutralizes spreadsheet formulas' do
      AssignmentParticipant.find_by(user_id: alice.id).update!(handle: '=SUM(A1)')
      csv = described_class.new(adapter: adapter, columns: %w[handle]).to_csv
      expect(csv).to include("'=SUM(A1)")
    end

    it 'round-trips: re-importing an export creates nothing new' do
      csv = described_class.new(adapter: adapter).to_csv

      expect(import(csv)).to have_attributes(committed: true, created: 0, skipped: 2, errors: [])
    end

    it 'round-trips into an empty assignment' do
      csv = described_class.new(adapter: adapter).to_csv
      other = DataTransfer::Adapters::AssignmentRoster.new(create(:assignment))

      result = DataTransfer::Importer.new(adapter: other, io: StringIO.new(csv)).call
      expect(result).to have_attributes(created: 2, ignored_columns: [])
    end
  end
end
