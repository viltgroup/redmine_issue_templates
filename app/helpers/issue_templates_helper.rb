module IssueTemplatesHelper
  def project_tracker?(tracker, project)
    return false unless tracker.present?

    project.trackers.exists?(tracker.id)
  end

  def non_project_tracker_msg(flag)
    return '' if flag

    "<font class=\"non_project_tracker\">#{l(:unused_tracker_at_this_project)}</font>".html_safe
  end

  def template_target_trackers(project, issue_template)
    trackers = project.trackers
    trackers |= [issue_template.tracker] unless issue_template.tracker.blank?
    trackers.collect { |obj| [obj.name, obj.id] }
  end

  TEMPLATE_FIELD_LABELS = {
    'status_id' => :field_status, 'priority_id' => :field_priority, 'assigned_to_id' => :field_assigned_to,
    'category_id' => :field_category, 'fixed_version_id' => :field_fixed_version,
    'parent_issue_id' => :field_parent_issue, 'start_date' => :field_start_date, 'due_date' => :field_due_date,
    'estimated_hours' => :field_estimated_hours, 'done_ratio' => :field_done_ratio,
    'is_private' => :field_is_private, 'watcher_user_ids' => :label_issue_watchers
  }.freeze

  # Input for a core field on the template form's field values, in the manner of
  # Redmine's bulk edit form: "(no change)" leaves the field alone.
  def template_core_field_tag(field, field_values, prefix, id_prefix, value)
    name = "#{prefix}[#{field}]"
    tag_id = "#{id_prefix}_#{field}"
    project = field_values.project

    case field
    when 'status_id'
      statuses = field_values.tracker.issue_statuses.presence || IssueStatus.sorted.to_a
      template_select_tag(name, tag_id, statuses.map { |s| [s.name, s.id.to_s] }, value)
    when 'priority_id'
      template_select_tag(name, tag_id, IssuePriority.active.map { |p| [p.name, p.id.to_s] }, value)
    when 'assigned_to_id'
      template_assignee_tag(name, tag_id, project.assignable_users(field_values.tracker).to_a, value)
    when 'category_id'
      template_select_tag(name, tag_id, project.issue_categories.map { |c| [c.name, c.id.to_s] }, value,
                          none: true)
    when 'fixed_version_id'
      versions = project.shared_versions.open.to_a.sort
      options = versions.map do |version|
        [version.project == project ? version.name : "#{version.project} - #{version.name}", version.id.to_s]
      end
      template_select_tag(name, tag_id, options, value, none: true)
    when 'done_ratio'
      interval = Setting.issue_done_ratio_interval.to_i
      interval = 10 unless interval.positive?
      template_select_tag(name, tag_id, (0..100).step(interval).map { |r| ["#{r} %", r.to_s] }, value)
    when 'is_private'
      template_select_tag(name, tag_id, [[l(:general_text_Yes), '1'], [l(:general_text_No), '0']], value)
    when 'watcher_user_ids'
      principals = (project.users.to_a + project.principals.merge(Group.givable).to_a).uniq.select(&:active?).sort
      select_tag("#{name}[]", options_for_select(principals.map { |p| [p.name, p.id.to_s] }, value),
                 id: tag_id, multiple: true, size: principals.size.clamp(3, 8))
    when 'start_date', 'due_date'
      template_clearable_tag(date_field_tag(name, template_text_value(value), id: tag_id, size: 10) +
                               calendar_for(tag_id), name, tag_id, value)
    else
      template_clearable_tag(text_field_tag(name, template_text_value(value), id: tag_id, size: 10),
                             name, tag_id, value)
    end
  end

  # Input for a custom field on the template form's field values
  def template_custom_field_tag(custom_field, field_values, prefix, id_prefix, value)
    name = "#{prefix}[custom_field_values][#{custom_field.id}]"
    name += '[]' if custom_field.multiple?
    tag_id = "#{id_prefix}_custom_field_values_#{custom_field.id}"
    clearable = !custom_field.is_required?
    css = custom_field.css_classes

    case custom_field.field_format
    when 'string', 'link', 'int', 'float'
      template_clearable_tag(text_field_tag(name, template_text_value(value), id: tag_id, class: css),
                             name, tag_id, value, clearable: clearable)
    when 'text'
      template_clearable_tag(text_area_tag(name, template_text_value(value), id: tag_id, class: css, rows: 3),
                             name, tag_id, value, clearable: clearable)
    when 'date'
      template_clearable_tag(date_field_tag(name, template_text_value(value), id: tag_id, class: css, size: 10) +
                               calendar_for(tag_id), name, tag_id, value, clearable: clearable)
    when 'progressbar'
      interval = custom_field.respond_to?(:ratio_interval) ? custom_field.ratio_interval.to_i : 0
      interval = 10 unless interval.positive?
      options = (0..100).step(interval).map { |r| ["#{r} %", r.to_s] }
      template_select_tag(name, tag_id, options, value, none: clearable)
    else
      # Lists, booleans, enumerations, users and versions, as on core's bulk edit form.
      # A user field's "<< me >>" option holds the id of whoever edits the template,
      # which would read as the person applying it, so it is left out.
      options = custom_field.possible_values_options(field_values.issue).reject do |label, id|
        id == User.current.id && label.to_s.start_with?('<<')
      end
      template_list_tag(custom_field, name, tag_id, options, value, css)
    end
  end

  # A custom field select: "(no change)" unless it takes several values (then
  # nothing selected means no change), and "none" unless the field is required
  def template_list_tag(custom_field, name, tag_id, options, value, css)
    choices = []
    choices << [l(:label_no_change_option), ''] unless custom_field.multiple?
    choices << [l(:label_none), '__none__'] unless custom_field.is_required?
    select_tag(name, options_for_select(choices + options, IssueTemplateFieldValues.form_value(value, '__none__')),
               id: tag_id, class: css, multiple: custom_field.multiple?)
  end

  def template_field_label(field)
    l(TEMPLATE_FIELD_LABELS.fetch(field))
  end

  # A select whose first option, "(no change)", leaves the field alone
  def template_select_tag(name, tag_id, options, value, none: false)
    choices = [[l(:label_no_change_option), '']]
    choices << [l(:label_none), 'none'] if none
    select_tag(name, options_for_select(choices + options, IssueTemplateFieldValues.form_value(value, 'none')),
               id: tag_id)
  end

  # "<< me >>" is kept as 'me', so it assigns the issue to whoever creates it
  def template_assignee_tag(name, tag_id, principals, value)
    selected = IssueTemplateFieldValues.form_value(value, 'none')
    users, groups = principals.uniq.sort.partition { |principal| principal.is_a?(User) }
    user_options = users.map { |user| [user.name, user.id.to_s] }
    tags = options_for_select([[l(:label_no_change_option), ''], [l(:label_nobody), 'none'],
                               ["<< #{l(:label_me)} >>", 'me']], selected)
    tags += if groups.any?
              grouped_options_for_select([[l(:label_user_plural), user_options],
                                          [l(:label_group_plural), groups.map { |group| [group.name, group.id.to_s] }]],
                                         selected)
            else
              options_for_select(user_options, selected)
            end
    select_tag(name, tags, id: tag_id)
  end

  # A text or date input followed by Redmine's "Clear" check box, which disables
  # the input and submits "none" in its place
  def template_clearable_tag(field_tag, name, tag_id, value, clearable: true)
    return field_tag unless clearable

    clear = check_box_tag(name, 'none', value == '', id: nil, data: { disables: "##{tag_id}" })
    field_tag + content_tag('label', clear + l(:button_clear), class: 'inline')
  end

  def template_text_value(value)
    value.is_a?(String) && value != '' ? value : nil
  end

  def options_for_template_pulldown(options)
    options.map do |option|
      text = option.try(:name).to_s
      tag_builder.content_tag_string(:option, text, option, true)
    end.join("\n").html_safe
  end
end
