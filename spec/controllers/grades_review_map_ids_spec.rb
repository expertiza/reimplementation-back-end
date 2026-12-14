# frozen_string_literal: true

require 'rails_helper'

RSpec.describe GradesController, type: :controller do
  it 'lists a map id only for reviews that have a score column, in column order' do
    allow(controller).to receive(:current_user_has_all_heatgrid_data_privileges?).and_return(true)
    scored = double(item: double(item_type: 'Scale'))
    map = lambda do |id, name, scores|
      double(id: id, reviewer: double(fullname: name),
             responses: [double(round: 1, is_submitted: true, scores: scores)])
    end
    maps = [map.call(1, 'Zoe', [scored]), map.call(2, 'Abe', []), map.call(3, 'Amy', [scored])]

    expect(controller.send(:submitted_map_ids_by_round, { 'Review-Round-1': [] }, maps)).to eq([[3, 1]])
  end
end
