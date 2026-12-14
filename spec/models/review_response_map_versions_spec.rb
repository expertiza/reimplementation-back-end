# frozen_string_literal: true

require 'rails_helper'

# When a review has to be redone (new round, or the team resubmitted).
RSpec.describe ReviewResponseMap, '#outdated?' do
  let(:assignment) { instance_double(Assignment) }
  let(:map) { described_class.new(reviewee_id: 1, reviewed_object_id: 2) }
  let(:resubmitted) { false }

  before do
    allow(map).to receive_messages(assignment: assignment, current_round: 2)
    allow(DueDate).to receive(:current_stage_for).and_return('review')
    allow(SubmissionRecord).to receive_message_chain(:where, :where, :exists?).and_return(resubmitted)
  end

  def response(round:, submitted: true)
    Response.new(round: round, is_submitted: submitted, updated_at: 1.day.ago)
  end

  it('is outdated when from an earlier round') { expect(map.outdated?(response(round: 1))).to be true }
  it('keeps a current-round review') { expect(map.outdated?(response(round: 2))).to be false }
  it('keeps a response with no round') { expect(map.outdated?(response(round: nil, submitted: false))).to be false }

  it 'never starts a new version once the assignment is finished' do
    allow(DueDate).to receive(:current_stage_for).and_return('Finished')
    expect(map.outdated?(response(round: 1))).to be false
  end

  context 'when the team resubmitted' do
    let(:resubmitted) { true }

    it('outdates a submitted review') { expect(map.outdated?(response(round: 2))).to be true }
    it('keeps a draft') { expect(map.outdated?(response(round: 2, submitted: false))).to be false }
  end
end

RSpec.describe ReviewResponseMap, '#current_questionnaire' do
  def link(type, round)
    questionnaire = instance_double(Questionnaire, questionnaire_type: type)
    instance_double(AssignmentQuestionnaire, questionnaire: questionnaire, used_in_round: round)
  end

  it 'falls back to the last review rubric, never the teammate one' do
    review = link('ReviewQuestionnaire', 1)
    links = [link('TeammateReviewQuestionnaire', nil), review]
    relation = double(order: links)
    allow(relation).to receive(:includes).and_return(relation)
    assignment = double(assignment_questionnaires: relation)
    map = described_class.new
    allow(map).to receive_messages(assignment: assignment, current_round: 2)

    expect(map.current_questionnaire).to eq(review.questionnaire)
  end
end
