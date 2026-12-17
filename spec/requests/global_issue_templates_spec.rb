# frozen_string_literal: true

require_relative '../spec_helper'
require File.expand_path(File.dirname(__FILE__) + '/../support/controller_helper')

RSpec.configure do |c|
  c.include ControllerHelper
end

RSpec.describe 'Global Issue Template', type: :request do
  let(:user) { FactoryBot.create(:user, login: 'test-manager', password: 'password', language: 'en', admin: admin) }
  let(:project) { FactoryBot.create(:project, enabled_module_names: %w[issue_templates]) }

  before do
    FactoryBot.create(:member, roles: [Role.find_by(name: 'Issue templates viewer') || FactoryBot.create(:role, :issue_templates_viewer)], principal: user, project: project)

    login_request(user.login, 'password')
  end

  context '管理者の場合' do
    let(:admin) { true }

    it 'returns ok' do
      get orphaned_templates_global_issue_templates_path

      expect(response).to have_http_status :ok
    end
  end

  context '管理者ではない場合' do
    let(:admin) { false }

    it 'returns forbidden' do
      get orphaned_templates_global_issue_templates_path

      expect(response).to have_http_status :forbidden
    end

    context 'with a global template' do
      let(:tracker) { FactoryBot.create(:tracker, :with_default_status) }
      let!(:template) { FactoryBot.create(:global_issue_template, tracker: tracker, title: 'Kept title', enabled: false) }

      it 'cannot create one' do
        expect do
          post global_issue_templates_path,
               params: { global_issue_template: { title: 'New title', description: 'description', tracker_id: tracker.id } }
        end.not_to change(GlobalIssueTemplate, :count)
        expect(response).to have_http_status :forbidden
      end

      it 'cannot change one' do
        patch global_issue_template_path(template), params: { global_issue_template: { title: 'Changed title' } }

        expect(response).to have_http_status :forbidden
        expect(template.reload.title).to eq 'Kept title'
      end

      it 'cannot delete one' do
        delete global_issue_template_path(template)

        expect(response).to have_http_status :forbidden
        expect(GlobalIssueTemplate.exists?(template.id)).to be true
      end
    end
  end
end
