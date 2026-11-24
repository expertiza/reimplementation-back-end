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

    it 'validates without writing during a dry run' do
      result = import("username\nalice\nnobody\n", dry_run: true)

      expect(result).to have_attributes(committed: false, dry_run: true, created: 1)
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
      expect { import('a' * (DataTransfer::Importer::MAX_BYTES + 1)) }.to raise_error(DataTransfer::FileError, /too large/)
      expect { import("username\n\xFF\n".b) }.to raise_error(DataTransfer::FileError, /UTF-8/)
    end

    it 'enforces the row limit' do
      stub_const('DataTransfer::Importer::MAX_ROWS', 1)
      expect { import("username\nalice\nbob\n") }.to raise_error(DataTransfer::FileError, /Too many rows/)
    end

    it 'rejects an invalid on_error value' do
      expect { import("username\nalice\n", on_error: :explode) }.to raise_error(ArgumentError)
    end
  end

  describe DataTransfer::Exporter do
    before { import("username,handle\nalice,ali\nbob,bob\n") }

    it 'exports all exportable fields by default' do
      rows = CSV.parse(described_class.new(adapter: adapter).to_csv, headers: true)

      expect(rows.headers).to eq(%w[username name email handle can_submit can_review can_take_quiz can_mentor])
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
      expect(result).to have_attributes(created: 2, ignored_columns: %w[name email])
    end
  end
end
