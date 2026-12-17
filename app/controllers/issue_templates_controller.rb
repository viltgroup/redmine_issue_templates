# frozen_string_literal: true

# noinspection ALL
class IssueTemplatesController < ApplicationController
  layout 'base'
  helper :issues
  include IssueTemplatesCommon
  include ProjectTemplatesCommon
  menu_item :issues
  before_action :find_tracker, :find_issue_project, :find_templates, only: %i[set_pulldown list_templates]

  def index
    project_id = @project.id
    project_templates = IssueTemplate.search_by_project(project_id)

    # pick up used tracker ids
    tracker_ids = @project.trackers.pluck(:id)

    @template_map = {}
    tracker_ids.each do |tracker_id|
      templates = project_templates.search_by_tracker(tracker_id).sorted
      @template_map[Tracker.find(tracker_id)] = templates if templates.any?
    end

    setting = IssueTemplateSetting.find_or_create(project_id)
    @inherit_templates = setting.get_inherit_templates

    @global_issue_templates = global_templates(tracker_ids)

    respond_to do |format|
      format.html do
        render layout: !request.xhr?,
               locals: { apply_all_projects: apply_all_projects?, tracker_ids: tracker_ids }
      end
      format.api do
        render locals: { project_templates: project_templates }
      end
    end
  end

  def new
    if params[:copy_from].present?
      # Only a template of the project in the URL, whose permissions were checked
      source = IssueTemplate.where(project_id: @project.id).find_by(id: params[:copy_from])
      return render_404 if source.nil?

      @issue_template = source.dup
      @issue_template.title = @issue_template.copy_title
    else
      # create empty instance
      @issue_template ||= IssueTemplate.new(author: @user, project: @project)
    end
    render render_form_params
  end

  def create
    @issue_template = IssueTemplate.new
    @issue_template.author = User.current
    @issue_template.project = @project
    @issue_template.safe_attributes = template_params
    assign_field_values(@issue_template, @project)

    # TODO: Should return validation error in case mandatory fields are blank.
    save_and_flash(:notice_successful_create, :new) && return
  end

  def update
    @issue_template.safe_attributes = template_params
    assign_field_values(@issue_template, @project)
    save_and_flash(:notice_successful_update, :show)
  end

  # load template description
  def load
    issue_template = loadable_template
    return render_404 if issue_template.nil?

    template = issue_template.generate_json.except('builtin_fields_json')
    if builtin_fields_enabled?
      template[:field_values] = IssueTemplateFieldValues.form_params(issue_template.field_values)
      template[:watcher_user_ids] = IssueTemplateFieldValues.watcher_ids(issue_template.field_values)
    end

    render plain: { issue_template.class::Config::JSON_OBJECT_NAME => template }.to_json
  end

  # update pulldown
  def set_pulldown
    @group = []
    @default_template = nil

    add_templates_to_group(@issue_templates)
    add_templates_to_group(@inherit_templates, class: 'inherited')
    add_templates_to_group(@global_templates, class: 'global')

    if loadable_trigger?
      @group[@default_template].selected = 'selected'
    end

    render action: '_template_pulldown', layout: false,
           locals: { is_triggered_by: request.parameters[:is_triggered_by], grouped_options: @group,
                     should_replaced: setting.should_replaced, default_template: @default_template }
  end

  #
  # List templates associated with tracker and project.
  # TODO: refactor here. Duplicate with set_pulldown....
  #
  def list_templates
    (default_global, default_inherit, default_project) = default_templates

    default_template = default_inherit.presence || default_global
    default_template = default_project.presence || default_template

    respond_to do |format|
      format.html do
        render action: '_list_templates',
               layout: false,
               locals: { default_template: default_template,
                         issue_templates: @issue_templates,
                         inherit_templates: @inherit_templates,
                         global_issue_templates: @global_templates }
      end
      format.api do
        render action: '_list_templates',
               locals: { default_template: default_template,
                         issue_templates: @issue_templates,
                         inherit_templates: @inherit_templates,
                         global_issue_templates: @global_templates }
      end
    end
  end

  def menu_items
    { issue_templates: { default: :issue_templates, actions: {} } }
  end

  # preview
  def preview
    issue_template = params[:issue_template]
    @text = (issue_template ? issue_template[:description] : nil)
    render partial: 'common/preview'
  end

  private

  def orphaned
    IssueTemplate.orphaned(@project.id)
  end

  # Only a template of the project in the URL, whose permissions were checked
  def find_object
    @issue_template = IssueTemplate.where(project_id: @project.id).find(params[:id])
  rescue ActiveRecord::RecordNotFound
    render_404
  end

  # The issue form sends the project chosen in it, which then replaces the one in
  # the URL, so its permissions are checked too
  def find_issue_project
    return if params[:issue_project_id].blank?

    project = Project.find(params[:issue_project_id])
    return render_403 unless User.current.allowed_to?(:show_issue_templates, project)

    @project = project
  rescue ActiveRecord::RecordNotFound
    render_404
  end

  # The template to load, if the issue form of the project in params[:project_id]
  # offers it to the current user: one of the project's own templates, one shared
  # by an ancestor the project inherits templates from, or a global template of
  # the project. Admins can load any template.
  def loadable_template
    global = params[:template_type] == 'global'
    template = (global ? GlobalIssueTemplate : IssueTemplate).find(params[:template_id])
    return template if User.current.admin?

    project = Project.find(params[:project_id])
    return unless User.current.allowed_to?(:show_issue_templates, project)

    offered = if global
                apply_all_projects? || template.project_ids.include?(project.id)
              else
                template.project_id == project.id || inherited_by?(template, project)
              end
    template if offered
  rescue ActiveRecord::RecordNotFound
    nil
  end

  def inherited_by?(template, project)
    template.enabled_sharing? &&
      project.ancestors.where(id: template.project_id).exists? &&
      IssueTemplateSetting.find_by(project_id: project.id)&.enabled_inherit_templates?
  end

  def find_templates
    @issue_templates = issue_templates
    @inherit_templates = inherit_templates
    @global_templates = global_templates(@tracker.id)
  end

  def template
    @issue_template
  end

  def setting
    IssueTemplateSetting.find_or_create(@project.id)
  end

  def global_templates(tracker_id)
    return [] if apply_all_projects? && templates_exist?

    project_id = apply_all_projects? ? nil : @project.id
    GlobalIssueTemplate.get_templates_for_project_tracker(project_id, tracker_id)
  end

  def default_templates
    [@global_templates, @inherit_templates, @issue_templates].map do |templates|
      templates.try(:is_default).try(:first)
    end
  end

  def default_template_index
    @default_template.blank? ? @group.length - 1 : @default_template
  end

  def add_templates_to_group(templates, option = {})
    templates.each do |template|
      @group << template.template_struct(option)
      next unless template.is_default == true

      @default_template = default_template_index
    end
  end

  def issue_templates
    IssueTemplate.get_templates_for_project_tracker(@project.id, @tracker.id)
  end

  def inherit_templates
    setting.get_inherit_templates(@tracker)
  end

  def template_params
    params.require(:issue_template).permit(:tracker_id, :title, :note, :issue_title, :description, :is_default,
                                           :enabled, :author_id, :position, :enabled_sharing,
                                           :related_link, :link_title)
  end

  def templates_exist?
    @inherit_templates.present? || @issue_templates.present?
  end

  def render_form_params
    child_project_used_count = template&.used_projects&.count

    { layout: !request.xhr?,
      locals: { issue_template: template, project: @project, child_project_used_count: child_project_used_count,
                builtin_fields_enable: builtin_fields_enabled? } }
  end

  def field_values_project
    @project
  end

  def template_object_name
    'issue_template'
  end

  def loadable_trigger?
    is_triggered_by = request.parameters[:is_triggered_by]
    is_update_issue = request.parameters[:is_update_issue]

    return false if is_triggered_by.present? && is_triggered_by != 'issue_tracker_id'
    return @default_template.present? && (is_update_issue.blank? || is_update_issue != 'true')
  end
end
