# frozen_string_literal: true

require 'rails_helper'

RSpec.describe AssignmentTeam, '#has_submissions?' do
  let(:folder) { Dir.mktmpdir }
  let(:team) { AssignmentTeam.new(directory_num: 0) }

  before { allow(team).to receive(:path).and_return(folder) }
  after { FileUtils.remove_entry(folder) }

  it 'is false for an empty folder' do
    FileUtils.mkdir_p(File.join(folder, 'sub'))
    expect(team.has_submissions?).to be false
  end

  it 'is true once a file is uploaded' do
    FileUtils.mkdir_p(File.join(folder, 'sub'))
    File.write(File.join(folder, 'sub', 'work.pdf'), 'x')
    expect(team.has_submissions?).to be true
  end

  it 'counts a link, but not an emptied link list' do
    team.submitted_hyperlinks = YAML.dump(['http://example.com'])
    expect(team.has_submissions?).to be true
    team.submitted_hyperlinks = YAML.dump([])
    expect(team.has_submissions?).to be false
  end

  it 'is false before the team has a folder' do
    team.directory_num = nil
    expect(team.submitted_files).to eq([])
  end
end
