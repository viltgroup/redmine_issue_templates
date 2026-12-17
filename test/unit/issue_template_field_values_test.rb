require File.expand_path(File.dirname(__FILE__) + '/../test_helper')

class IssueTemplateFieldValuesTest < ActiveSupport::TestCase
  fixtures :projects, :users, :roles, :members, :member_roles, :trackers, :projects_trackers,
           :issue_statuses, :enumerations, :issue_categories, :versions

  def setup
    User.current = nil
    @tracker = Tracker.find(1)
    @project = Project.find(1)
  end

  def test_normalize_keeps_the_valid_values_of_the_fields_offered
    values = IssueTemplateFieldValues.new(tracker: @tracker, project: @project).normalize(
      'priority_id' => '5', 'category_id' => 'none', 'start_date' => '', 'due_date' => '2026-13',
      'status_id' => 'not an id', 'assigned_to_id' => 'me', 'parent_issue_id' => '#3',
      'estimated_hours' => '1h30', 'watcher_user_ids' => ['', '2', '3'], 'unknown_field' => 'foo'
    )

    assert_equal({ 'priority_id' => '5', 'assigned_to_id' => 'me', 'category_id' => '',
                   'parent_issue_id' => '3', 'estimated_hours' => '1h30', 'watcher_user_ids' => %w[2 3] },
                 values)
  end

  def test_normalize_accepts_parameters
    params = ActionController::Parameters.new('priority_id' => '5', 'watcher_user_ids' => ['__none__'])
    values = IssueTemplateFieldValues.new(tracker: @tracker, project: @project).normalize(params)

    assert_equal({ 'priority_id' => '5', 'watcher_user_ids' => [] }, values)
  end

  def test_normalize_custom_values
    number = IssueCustomField.create!(name: 'Template number', field_format: 'int',
                                      is_for_all: true, tracker_ids: [@tracker.id])
    list = IssueCustomField.create!(name: 'Template list', field_format: 'list', possible_values: %w[a b c],
                                    multiple: true, is_for_all: true, tracker_ids: [@tracker.id])
    other = IssueCustomField.create!(name: 'Other tracker', field_format: 'string',
                                     is_for_all: true, tracker_ids: [2])
    field_values = IssueTemplateFieldValues.new(tracker: @tracker, project: @project)

    values = field_values.normalize('custom_field_values' => { number.id.to_s => 'abc',
                                                               list.id.to_s => ['', 'a', 'b'],
                                                               other.id.to_s => 'x' })
    assert_equal({ 'custom_field_values' => { list.id.to_s => %w[a b] } }, values)

    values = field_values.normalize('custom_field_values' => { number.id.to_s => '42',
                                                               list.id.to_s => ['__none__'] })
    assert_equal({ 'custom_field_values' => { number.id.to_s => '42', list.id.to_s => [] } }, values)
  end

  def test_global_templates_cannot_set_project_fields
    field_values = IssueTemplateFieldValues.new(tracker: @tracker)

    assert_includes field_values.core_fields, 'priority_id'
    assert_not_includes field_values.core_fields, 'category_id'
    assert_not_includes field_values.core_fields, 'watcher_user_ids'
    assert_equal({ 'priority_id' => '5' },
                 field_values.normalize('priority_id' => '5', 'category_id' => '1', 'assigned_to_id' => 'me'))
  end

  def test_no_fields_without_a_tracker
    field_values = IssueTemplateFieldValues.new(tracker: nil, project: @project)

    assert_equal [], field_values.core_fields
    assert_equal [], field_values.custom_fields
    assert_equal({}, field_values.normalize('priority_id' => '5'))
  end

  def test_form_params
    stored = { 'priority_id' => '5', 'category_id' => '', 'watcher_user_ids' => %w[2 3],
               'custom_field_values' => { '1' => 'MySQL', '7' => [], '8' => %w[a b] } }

    assert_equal [['issue[priority_id]', '5'], ['issue[category_id]', ''],
                  ['issue[custom_field_values][1]', 'MySQL'], ['issue[custom_field_values][7][]', ''],
                  ['issue[custom_field_values][8][]', 'a'], ['issue[custom_field_values][8][]', 'b']],
                 IssueTemplateFieldValues.form_params(stored)
    assert_equal %w[2 3], IssueTemplateFieldValues.watcher_ids(stored)
  end

  def test_form_params_of_old_or_empty_data
    assert_equal [], IssueTemplateFieldValues.form_params(nil)
    assert_equal [], IssueTemplateFieldValues.form_params('issue_priority_id' => 'High')
    assert_equal [], IssueTemplateFieldValues.watcher_ids({})
  end
end
