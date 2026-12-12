# frozen_string_literal: true

RSpec.describe TeammateReviewResponseMap, type: :model do
  describe '#questionnaire' do
    it 'returns associated questionnaire' do
      questionnaire = double('Questionnaire')
      assignment = double('Assignment')
      teammate_review_response_map = TeammateReviewResponseMap.new
      allow(teammate_review_response_map).to receive(:assignment).and_return(assignment)
      allow(assignment).to receive_message_chain(:questionnaires, :find_by).with(type: 'TeammateReviewQuestionnaire').and_return(questionnaire)
      expect(teammate_review_response_map.questionnaire).to eq(questionnaire)
    end
  end

  describe '#questionnaire_by_duty' do
    it 'returns the questionnaire bound to the duty' do
      questionnaire = double('Questionnaire')
      assignment = double('Assignment')
      teammate_review_response_map = TeammateReviewResponseMap.new
      allow(teammate_review_response_map).to receive(:assignment).and_return(assignment)
      allow(assignment).to receive_message_chain(:questionnaires, :find_by).with(duty_id: 1).and_return(questionnaire)
      expect(teammate_review_response_map.questionnaire_by_duty(1)).to eq(questionnaire)
    end
    it 'returns the default questionnaire when none is bound to the duty' do
      questionnaire = double('Questionnaire')
      assignment = double('Assignment')
      teammate_review_response_map = TeammateReviewResponseMap.new
      allow(teammate_review_response_map).to receive(:assignment).and_return(assignment)
      allow(assignment).to receive_message_chain(:questionnaires, :find_by).with(duty_id: 1).and_return(nil)
      allow(assignment).to receive_message_chain(:questionnaires, :find_by).with(type: 'TeammateReviewQuestionnaire').and_return(questionnaire)
      expect(teammate_review_response_map.questionnaire_by_duty(1)).to eq(questionnaire)
    end
  end
end