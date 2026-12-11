# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Participant enrollment' do
  let(:user) { create(:user) }

  shared_examples 'an enrollable roster' do |klass|
    it 'creates a participant with the username as handle when the user has none' do
      user.update!(handle: nil)
      participant, created = klass.find_or_add_participant(parent_id: parent.id, user: user)

      expect(created).to be true
      expect(participant).to be_persisted
      expect(participant.handle).to eq(user.username)
    end

    it 'returns the winning participant when a concurrent enrollment hits the unique index' do
      winner, = klass.find_or_add_participant(parent_id: parent.id, user: user)
      allow(klass).to receive(:find_by).and_call_original
      allow(klass).to receive(:find_by).with(parent_id: parent.id, user_id: user.id).and_return(nil, winner)
      allow(klass).to receive(:create!).and_raise(ActiveRecord::RecordNotUnique)

      participant, created = klass.find_or_add_participant(parent_id: parent.id, user: user)

      expect(created).to be false
      expect(participant).to eq(winner)
    end

    it 'uses the user handle when unused in this roster' do
      user.update!(handle: 'cool_handle')
      participant, = klass.find_or_add_participant(parent_id: parent.id, user: user)

      expect(participant.handle).to eq('cool_handle')
    end

    it 'falls back to the username when the handle is taken in this roster' do
      other = create(:user, handle: 'dup')
      klass.find_or_add_participant(parent_id: parent.id, user: other)
      user.update!(handle: 'dup')

      participant, = klass.find_or_add_participant(parent_id: parent.id, user: user)
      expect(participant.handle).to eq(user.username)
    end

    it 'is idempotent: a second enrollment creates no duplicate' do
      first, = klass.find_or_add_participant(parent_id: parent.id, user: user)

      expect do
        second, created = klass.find_or_add_participant(parent_id: parent.id, user: user)
        expect(created).to be false
        expect(second).to eq(first)
      end.not_to change(klass, :count)
    end
  end

  describe AssignmentParticipant do
    let(:parent) { create(:assignment) }
    include_examples 'an enrollable roster', AssignmentParticipant

    it '#add_participant accepts a user or an id and rejects duplicates' do
      expect(parent.add_participant(user)).to be_a(AssignmentParticipant)
      expect { parent.add_participant(user.id) }.to raise_error(/already a participant/)
    end

    it '#set_handle works when the user has a handle' do
      user.update!(handle: 'h1')
      participant = create(:assignment_participant, assignment: parent, user: user, handle: 'tmp')
      expect { participant.set_handle }.not_to raise_error
      expect(participant.reload.handle).to eq('h1')
    end
  end

  describe CourseParticipant do
    let(:parent) { create(:course) }
    include_examples 'an enrollable roster', CourseParticipant

    it 'Course#add_participant enrolls once and rejects duplicates' do
      expect(parent.add_participant(user.id)).to be_a(CourseParticipant)
      expect { parent.add_participant(user) }.to raise_error(/already a participant/)
      expect { parent.add_participant(0) }.to raise_error(/does not exist/)
    end
  end

  it 'refuses to enroll via the abstract Participant class' do
    expect { Participant.find_or_add_participant(parent_id: 1, user: user) }.to raise_error(NotImplementedError)
  end
end
