# frozen_string_literal: true

class NoteTemplatesController < ApplicationController
  include ProjectTemplatesCommon
  layout 'base'
  helper :issue_templates
  menu_item :issues

  def index
    project_id = @project.id
    note_templates = NoteTemplate.search_by_project(project_id).sorted

    # pick up used tracker ids
    tracker_ids = @project.trackers.pluck(:id)

    @template_map = {}
    tracker_ids.each do |tracker_id|
      templates = note_templates.search_by_tracker(tracker_id)
      @template_map[Tracker.find(tracker_id)] = templates if templates.any?
    end

    @global_note_templates = global_templates(tracker_ids)

    respond_to do |format|
      format.html do
        render layout: !request.xhr?,
               locals: { apply_all_projects: apply_all_projects?, tracker_ids: tracker_ids }
      end
      format.api do
        render locals: { note_templates: note_templates }
      end
    end
  end

  def new
    @note_template ||= NoteTemplate.new(author: @user, project: @project)
    render render_form_params
  end

  def create
    @note_template = NoteTemplate.new(template_params)
    @note_template.author = User.current
    @note_template.project = @project
    save_and_flash(:notice_successful_create, :new) && return
  end

  def update
    # Workaround in case author id is null
    @note_template.author = User.current if @note_template.author.blank?
    @note_template.safe_attributes = template_params
    @note_template.role_ids =
      if template_params.key?(:role_ids)
        template_params[:role_ids]
      else
        @note_template.note_visible_roles.pluck(:role_id)
      end

    save_and_flash(:notice_successful_update, :show)
  end

  # load template description
  def load
    note_template = loadable_note_template
    return render_404 if note_template.nil?

    render plain: note_template.template_json
  end

  def list_templates
    tracker_id = params[:tracker_id]
    project_id = params[:project_id]

    note_templates = NoteTemplate.visible_note_templates_condition(
      user_id: User.current.id, project_id: project_id, tracker_id: tracker_id
    ).sorted

    global_note_templates = GlobalNoteTemplate.visible_note_templates_condition(
      user_id: User.current.id, project_id: project_id, tracker_id: tracker_id
    ).sorted

    respond_to do |format|
      format.html do
        render action: '_list_note_templates',
               layout: false,
               locals: { note_templates: note_templates, global_note_templates: global_note_templates }
      end
    end
  end

  def destroy
    unless @note_template.destroy
      flash[:error] = l(:enabled_template_cannot_destroy)
      redirect_to action: :show, project_id: @project, id: @note_template
      return
    end

    flash[:notice] = l(:notice_successful_delete)
    redirect_to action: 'index', project_id: @project
  end

  def menu_items
    { note_templates: { default: :issue_templates, actions: {} } }
  end

  private

  # Only a template of the project in the URL, whose permissions were checked
  def find_object
    @note_template = NoteTemplate.where(project_id: @project.id).find(params[:id])
  rescue ActiveRecord::RecordNotFound
    render_404
  end

  # The note template to load, if the current user may see it: a project note
  # template needs the permission to see its project's templates, and a global one
  # must be offered to the project in the request, where the user needs that
  # permission. Visibility (open, roles, mine) applies to both. Admins can load
  # any global note template.
  def loadable_note_template
    user = User.current
    if template_params[:template_type] == 'global'
      note_template = GlobalNoteTemplate.find(template_params[:note_template_id])
      return note_template if user.admin?

      project = Project.find(template_params[:project_id])
      return unless user.allowed_to?(:show_issue_templates, project)

      GlobalNoteTemplate.visible_note_templates_condition(user_id: user.id, project_id: project.id, tracker_id: nil)
                        .find_by(id: note_template.id)
    else
      note_template = NoteTemplate.find(template_params[:note_template_id])
      return unless user.allowed_to?(:show_issue_templates, note_template.project)

      note_template if note_template.loadable?(user_id: user.id)
    end
  rescue ActiveRecord::RecordNotFound
    nil
  end

  def template_params
    params.require(:note_template)
          .permit(:note_template_id, :project_id, :template_type, :tracker_id, :name, :memo, :description,
                  :enabled, :author_id, :position, :visibility, role_ids: [])
  end

  def template
    @note_template
  end

  def render_form_params
    { layout: !request.xhr?,
      locals: { note_template: template, project: @project } }
  end

  def templates_exist?
    @note_templates.present?
  end

  def global_templates(tracker_id)
    return [] if apply_all_projects? && templates_exist?

    project_id = apply_all_projects? ? nil : @project.id
    GlobalNoteTemplate.get_templates_for_project_tracker(project_id, tracker_id)
  end
end
