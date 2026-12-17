# frozen_string_literal: true

module IssueTemplatesCommon
  extend ActiveSupport::Concern

  included do
    before_action :log_action, only: [:destroy]

    # logging action
    def log_action
      logger&.info "[#{self.class}] #{action_name} called by #{User.current.name}"
    end

    def plugin_setting
      Setting.plugin_redmine_issue_templates.with_indifferent_access
    end

    def apply_all_projects?
      plugin_setting['apply_global_template_to_all_projects'].to_s == 'true'
    end

    def apply_template_when_edit_issue?
      plugin_setting['apply_template_when_edit_issue'].to_s == 'true'
    end

    def builtin_fields_enabled?
      plugin_setting['enable_builtin_fields'].to_s == 'true'
    end
  end

  # Renders the template form's field values for another tracker, keeping the
  # values chosen so far for the fields that tracker also has.
  def field_values_form
    return render_404 unless builtin_fields_enabled?

    field_values = IssueTemplateFieldValues.new(tracker: Tracker.find_by(id: params[:tracker_id]),
                                                project: field_values_project)
    render partial: 'issue_templates/field_values',
           locals: { object_name: template_object_name, field_values: field_values,
                     values: field_values.normalize(submitted_field_values) }
  end

  def orphaned_templates
    render partial: 'common/orphaned', locals: { orphaned_templates: orphaned }
  end

  def apply_all_projects?
    plugin_setting['apply_global_template_to_all_projects'].to_s == 'true'
  end

  def destroy
    raise NotImplementedError, "You must implement #{self.class}##{__method__}"
  end

  private

  # Stores the field values submitted with the template form. A form without them
  # (the setting is off) leaves the stored values alone.
  def assign_field_values(template, project)
    return unless builtin_fields_enabled?

    submitted = submitted_field_values
    return if submitted.nil?

    template.builtin_fields_json =
      IssueTemplateFieldValues.new(tracker: template.tracker, project: project).normalize(submitted)
  end

  def submitted_field_values
    section = params[template_object_name]
    section[:field_values] if section.respond_to?(:key?)
  end

  # The project whose assignees, categories, versions and watchers a template can use
  def field_values_project
    nil
  end

  def template_object_name
    raise NotImplementedError, "You must implement #{self.class}##{__method__}"
  end
end
