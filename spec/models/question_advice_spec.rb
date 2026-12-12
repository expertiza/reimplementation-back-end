# frozen_string_literal: true

require 'rails_helper'

RSpec.describe QuestionAdvice, type: :model do
  include RolesHelper

  before(:each) { @roles = create_roles_hierarchy }

  let(:instructor) do
    User.create!(username: 'qadvice_prof', name: 'Prof', email: 'qadvice@example.com',
                 password_digest: 'password', role_id: @roles[:instructor].id)
  end

  let(:questionnaire) do
    Questionnaire.create!(name: 'Advice Q', questionnaire_type: 'AuthorFeedbackReview',
                           private: false, min_item_score: 0, max_item_score: 5, instructor_id: instructor.id)
  end

  let(:item) do
    Item.create!(questionnaire_id: questionnaire.id, txt: 'How was the submission?',
                 item_type: 'Text area', break_before: false)
  end

  it 'associates to its item through the legacy question_id column' do
    advice = QuestionAdvice.create!(question_id: item.id, score: 4, advice: 'Well done')

    expect(advice.item).to eq(item)
  end

  it 'is read through the singular question_advice table' do
    advice = QuestionAdvice.create!(question_id: item.id, score: 2, advice: 'ok')

    expect(QuestionAdvice.connection.select_value('SELECT COUNT(*) FROM question_advice').to_i).to eq(1)
    expect(QuestionAdvice.find(advice.id).item.id).to eq(item.id)
  end
end