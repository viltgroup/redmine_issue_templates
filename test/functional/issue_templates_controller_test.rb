require File.expand_path('../test_helper', __dir__)
require 'minitest/autorun'

class IssueTemplatesControllerTest < Redmine::ControllerTest
  fixtures :projects, :users, :roles, :trackers, :members, :member_roles, :enabled_modules,
           :issue_templates,
           :projects_trackers,
           :enumerations, :issue_statuses, :issue_categories, :versions

  include Redmine::I18n

  def setup
    @request.session[:user_id] = 2
    @request.env['HTTP_REFERER'] = '/'
    # Enabled Template module
    @project = Project.find(1)
    @project.enabled_modules << EnabledModule.new(name: 'issue_templates')
    @project.save!

    # Set default permission: show template
    Role.find(1).add_permission! :show_issue_templates
  end

  def test_get_index_with_non_existing_project
    # set non existing project
    get :index, params: { project_id: 100 }
    assert_response 404
  end

  def test_get_index_without_show_permission
    Role.find(1).remove_permission! :show_issue_templates
    get :index, params: { project_id: 1 }
    assert_response 403
  end

  def test_get_index_with_normal
    get :index, params: { project_id: 1 }
    assert_response :success
  end

  def test_show_with_non_existing_template
    get :show, params: { id: 100, project_id: 1 }
    assert_response 404
  end

  def test_show_return_json_hash
    get :load, params: { project_id: 1, template_id: 1 }
    assert_response :success
    assert_equal 'description1', json_response['issue_template']['description']
  end

  def test_show_return_json_hash_of_global
    get :load, params: { project_id: 1, template_id: 1, template_type: 'global' }
    assert_response :success
    assert_equal 'global description1', json_response['global_issue_template']['description']
  end

  def test_show_render_pulldown
    get :set_pulldown, params: { project_id: 1, issue_tracker_id: 1 }
    tracker = Tracker.find(1)
    assert_response :success
    assert_select "optgroup[label=#{tracker.name}]"
  end

  def test_new_template
    edit_permission

    get :new, params: { project_id: 1, author_id: 2 }
    assert_response :success
  end

  def test_create_template
    edit_permission

    num = IssueTemplate.count
    post :create, params: {
      issue_template: { title: 'newtitle', note: 'note',
                        description: 'description', tracker_id: 1, enabled: 1, author_id: 3 },
      project_id: 1
    }

    template = IssueTemplate.last
    assert_response :redirect

    assert_equal(num + 1, IssueTemplate.count)

    assert_not_nil template
    assert_equal('newtitle', template.title)
    assert_equal('note', template.note)
    assert_equal('description', template.description)
    assert_equal(1, template.project.id)
    assert_equal(1, template.tracker.id)
    assert_equal(2, template.author.id)

    assert_nil(template.checklist_json)
    assert_equal([], template.checklist)
  end

  def test_create_template_with_empty_title
    edit_permission

    num = IssueTemplate.count

    # when title blank, validation bloks to save.
    post :create, params: { issue_template:
      { title: '', note: 'note', description: 'description', tracker_id: 1, enabled: 1, author_id: 1 }, project_id: 1 }

    assert_response :success
    assert_equal(num, IssueTemplate.count)

    # render :new
    assert_select 'h2', text: "#{l(:issue_templates)} / #{l(:button_add)}"
    # Error message should be displayed.
    assert_select 'div#errorExplanation', { count: 1, text: /Template name cannot be blank/ }, @response.body.to_s
  end

  def test_preview_template
    edit_permission

    get :preview, params: { issue_template: { description: 'h1. Test data.' } }
    assert_select 'h1', /Test data\./, @response.body.to_s
  end

  def test_update_template
    edit_permission

    put :update, params: { id: 2,
                           issue_template: { description: 'Update Test template2' },
                           project_id: 1 }
    project = Project.find 1
    assert_response :redirect # show
    issue_template = IssueTemplate.find(2)
    assert_redirected_to controller: 'issue_templates',
                         action: 'show', id: issue_template.id, project_id: project
    assert_equal 'Update Test template2', issue_template.description
  end

  def test_update_template_with_empty_title
    edit_permission
    num = IssueTemplate.count

    # when title blank, validation bloks to save.
    put :update, params: { id: 2,
                           issue_template: { title: '' },
                           project_id: 1 }

    assert_response :success
    assert_equal(num, IssueTemplate.count)

    # render :show
    assert_select 'h2.issue_template', text: /#{l(:issue_templates)}: #2/
    assert_select 'div#edit-issue_template'
    # Error message should be displayed.
    assert_select 'div#errorExplanation', { count: 1, text: /Template name cannot be blank/ }, @response.body.to_s
  end

  def test_delete_template_fail_if_enabled
    edit_permission

    post :destroy, params: { id: 1, project_id: 1 }
    project = Project.find 1
    assert_redirected_to controller: 'issue_templates',
                         action: 'show', project_id: project, id: 1
    assert_match(/Only disabled template can be destroyed/, flash[:error])
  end

  def test_delete_template_success_if_disabled
    edit_permission

    template = IssueTemplate.find(1)
    template.enabled = false
    template.save
    post :destroy, params: { id: 1, project_id: 1 }
    project = Project.find 1
    assert_redirected_to controller: 'issue_templates',
                         action: 'index', project_id: project
    assert_raise(ActiveRecord::RecordNotFound) { IssueTemplate.find(1) }
  end

  def test_edit_template_failed_with_project_id_and_safe_attributes
    edit_permission

    put :update, params: { id: 2,
                           issue_template: { description: 'Update Test template2',
                                             project_id: 2, author_id: 2 },
                           project_id: 1 }
    project = Project.find 1
    assert_response :redirect # show
    issue_template = IssueTemplate.find(2)
    assert_redirected_to controller: 'issue_templates',
                         action: 'show', id: issue_template.id, project_id: project
    assert_equal 'Update Test template2', issue_template.description
    assert_equal(1, issue_template.project.id)
    assert_equal(1, issue_template.author.id)
  end

  def test_child_project_index
    child_project_setup

    get :index, params: { project_id: 1 }
    assert_response :success
    assert_select 'h2', text: l(:issue_template).to_s, count: 1
    assert !@response.body.match(%r{<h3>#{l(:label_inherited_templates)}</h3>})

    get :index, params: { project_id: 3 }
    assert_response :success
    assert_select 'h2', text: l(:issue_template).to_s, count: 1
    assert !@response.body.match(%r{<h3>#{l(:label_inherited_templates)}</h3>})
  end

  def test_child_project_index_with_inherit_templates
    child_project_setup

    setting = IssueTemplateSetting.find(3)
    setting.inherit_templates = true
    setting.save!

    get :index, params: { project_id: 3 }
    assert_response :success
    assert_select 'h2', text: l(:issue_template).to_s, count: 1
  end

  def test_child_project_render_pulldown_with_parent_template
    child_project_setup

    setting = IssueTemplateSetting.find(3)
    setting.inherit_templates = true
    setting.save!
    tracker = Tracker.find(1)
    get :set_pulldown, params: { project_id: 3, issue_tracker_id: 1 }
    assert_select "optgroup[label='#{tracker.name}']"
    assert_select 'option[value="1"]'
    assert_select 'option[class="global"]'
  end

  def test_load_returns_field_values_as_issue_form_params
    enable_field_values
    IssueTemplate.find(1).update!(builtin_fields_json: { 'priority_id' => '5', 'watcher_user_ids' => ['3'] })

    get :load, params: { project_id: 1, template_id: 1 }
    assert_response :success
    template = json_response['issue_template']
    assert_equal [['issue[priority_id]', '5']], template['field_values']
    assert_equal ['3'], template['watcher_user_ids']
    assert_not template.key?('builtin_fields_json')
  end

  def test_load_without_field_values_when_disabled
    IssueTemplate.find(1).update!(builtin_fields_json: { 'priority_id' => '5' })

    get :load, params: { project_id: 1, template_id: 1 }
    assert_response :success
    assert_not json_response['issue_template'].key?('field_values')
  end

  def test_field_values_form
    edit_permission
    enable_field_values

    get :field_values_form, params: { project_id: 1, tracker_id: 1,
                                      issue_template: { field_values: { priority_id: '5' } } }
    assert_response :success
    assert_select 'div#template_field_values[data-tracker-id="1"]'
    assert_select 'select#issue_template_field_values_priority_id option[selected="selected"][value="5"]'
    assert_select 'select#issue_template_field_values_category_id'
  end

  def test_field_values_form_without_edit_permission
    enable_field_values

    get :field_values_form, params: { project_id: 1, tracker_id: 1 }
    assert_response 403
  end

  def test_field_values_form_when_disabled
    edit_permission

    get :field_values_form, params: { project_id: 1, tracker_id: 1 }
    assert_response 404
  end

  def test_create_template_with_field_values
    edit_permission
    enable_field_values

    post :create, params: {
      issue_template: { title: 'with field values', description: 'description', tracker_id: 1, enabled: 1,
                        field_values: { submitted: '1', priority_id: '5', category_id: 'none', status_id: '' } },
      project_id: 1
    }
    assert_response :redirect
    assert_equal({ 'priority_id' => '5', 'category_id' => '' }, IssueTemplate.last.field_values)
  end

  def test_update_template_keeps_field_values_without_the_form
    edit_permission
    enable_field_values
    IssueTemplate.find(2).update!(builtin_fields_json: { 'priority_id' => '5' })

    put :update, params: { id: 2, issue_template: { description: 'Update Test template2' }, project_id: 1 }
    assert_response :redirect
    assert_equal({ 'priority_id' => '5' }, IssueTemplate.find(2).field_values)
  end

  # The URL's project is the one whose permissions are checked, so a template of
  # another project is not found through it
  def test_template_of_another_project_is_not_found_through_this_project
    edit_permission
    other = other_project_template

    get :show, params: { project_id: 1, id: other.id }
    assert_response 404

    put :update, params: { project_id: 1, id: other.id, issue_template: { description: 'changed' } }
    assert_response 404
    assert_equal 'Other project description', other.reload.description

    other.update!(enabled: false)
    post :destroy, params: { project_id: 1, id: other.id }
    assert_response 404
    assert IssueTemplate.exists?(other.id)
  end

  def test_copy_template_of_this_project
    edit_permission

    get :new, params: { project_id: 1, copy_from: 1 }
    assert_response :success
    assert_select 'input[name=?][value=?]', 'issue_template[title]', 'copy_of_title1'
  end

  def test_copy_template_of_another_project
    edit_permission
    other = other_project_template

    get :new, params: { project_id: 1, copy_from: other.id }
    assert_response 404
    assert_not_include 'Other project description', @response.body
  end

  def test_load_template_of_another_project
    other = other_project_template

    # Through a project where the user can see templates
    get :load, params: { project_id: 1, template_id: other.id }
    assert_response 404

    # Through its own project, where the module is not enabled
    get :load, params: { project_id: 2, template_id: other.id }
    assert_response 404

    get :load, params: { template_id: other.id }
    assert_response 404
  end

  def test_load_global_template_of_another_project
    get :load, params: { project_id: 1, template_id: 2, template_type: 'global' }
    assert_response 404
  end

  def test_load_inherited_template
    project = Project.find(3)
    project.enabled_modules << EnabledModule.new(name: 'issue_templates')
    member = Member.find_by(project_id: 3, user_id: 2) || Member.new(project: project, principal: User.find(2))
    member.role_ids = member.role_ids | [1]
    member.save!
    setting = IssueTemplateSetting.find(3)

    setting.update!(inherit_templates: true)
    get :load, params: { project_id: 3, template_id: 1 }
    assert_response :success
    assert_equal 'description1', json_response['issue_template']['description']

    setting.update!(inherit_templates: false)
    get :load, params: { project_id: 3, template_id: 1 }
    assert_response 404
  end

  def test_set_pulldown_for_an_issue_project_without_permission
    get :set_pulldown, params: { project_id: 1, issue_tracker_id: 1, issue_project_id: 2 }
    assert_response 403
  end

  def other_project_template
    IssueTemplate.create!(project_id: 2, tracker_id: 1, author_id: 1, title: 'Other project template',
                          description: 'Other project description', enabled: true)
  end

  def enable_field_values
    Setting.plugin_redmine_issue_templates = { 'enable_builtin_fields' => 'true' }
  end

  def json_response
    ActiveSupport::JSON.decode @response.body
  end

  def child_project_setup
    @project = Project.find(3)
    @project.enabled_modules << EnabledModule.new(name: 'issue_templates')
    @project.save!

    # do as Admin
    @request.session[:user_id] = 1
  end

  def edit_permission
    Role.find(1).add_permission! :edit_issue_templates
  end
end
