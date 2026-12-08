# frozen_string_literal: true

require 'spec_helper'
require 'facter'

describe 'duplicacy_crontab' do
  subject(:fact) { Facter.fact(:duplicacy_crontab) }

  before do
    Facter.clear
    load File.expand_path('../../../lib/facter/duplicacy_crontab.rb', __dir__)
  end

  after { Facter.clear }

  { '/usr/bin/crontab' => true, nil => false }.each do |path, expected|
    it "is #{expected} when crontab resolves to #{path.inspect}" do
      allow(Facter::Core::Execution).to receive(:which).with('crontab').and_return(path)
      expect(fact.value).to be(expected)
    end
  end
end
