# frozen_string_literal: true

#
# Field values a template sets on the new issue form besides the subject and the
# description: core fields (status, priority, assignee, category, ...) and custom
# fields.
#
# They are kept in the template's builtin_fields_json column in the shape of
# Redmine's own issue params, so they can be posted to the issue form as they are:
#
#   { 'category_id' => '3', 'assigned_to_id' => 'me', 'watcher_user_ids' => ['5'],
#     'custom_field_values' => { '2' => 'text', '7' => ['a', 'b'] } }
#
# A field that is not in the hash is left alone. An empty string (or an empty list,
# for fields with several values) clears the field.
#
class IssueTemplateFieldValues
  # In the order they are shown on the template form
  CORE_FIELDS = %w[status_id priority_id assigned_to_id category_id fixed_version_id parent_issue_id
                   start_date due_date estimated_hours done_ratio is_private watcher_user_ids].freeze

  # Fields whose values belong to a project, so global templates cannot set them
  PROJECT_FIELDS = %w[assigned_to_id category_id fixed_version_id watcher_user_ids].freeze
  PROJECT_FORMATS = %w[user version].freeze

  # A template cannot hold a file
  UNSUPPORTED_FORMATS = %w[attachment].freeze

  # What the "none" options and "Clear" check boxes of the form submit
  CLEAR_VALUES = %w[none __none__].freeze

  ID_FIELDS = %w[status_id priority_id category_id fixed_version_id done_ratio].freeze
  DATE_FIELDS = %w[start_date due_date].freeze

  # Custom field formats typed in by hand, so checked against the field's own rules
  # (number, date, regular expression, length) before they are stored
  TYPED_FORMATS = %w[string text link int float date].freeze

  attr_reader :tracker, :project

  def initialize(tracker:, project: nil)
    @tracker = tracker
    @project = project
  end

  # The core fields a template of this tracker (and project) can set
  def core_fields
    return [] if tracker.nil?

    fields = %w[status_id is_private watcher_user_ids] + tracker.core_fields
    fields -= %w[done_ratio] unless Issue.use_field_for_done_ratio?
    fields -= PROJECT_FIELDS if project.nil?
    CORE_FIELDS & fields
  end

  # The custom fields a template of this tracker (and project) can set
  def custom_fields
    return [] if tracker.nil?

    fields = project ? issue.available_custom_fields : tracker.custom_fields.sorted.to_a
    fields.reject do |field|
      UNSUPPORTED_FORMATS.include?(field.field_format) ||
        (project.nil? && PROJECT_FORMATS.include?(field.field_format))
    end
  end

  # An unsaved issue of this tracker and project, for the fields' possible values
  def issue
    @issue ||= Issue.new(project: project, tracker: tracker)
  end

  # Turns what the template form submitted into the hash to store. Only the fields
  # this tracker (and project) offer are kept. "(no change)" drops a field, and the
  # "none" options and "Clear" check boxes store an empty value.
  def normalize(submitted)
    submitted = to_hash(submitted)
    return {} if submitted.nil?

    values = {}
    core_fields.each do |field|
      next unless submitted.key?(field)

      value = field == 'watcher_user_ids' ? normalize_list(submitted[field]) : normalize_value(submitted[field])
      value = validate_core_value(field, value)
      values[field] = value unless value.nil?
    end

    custom_values = normalize_custom_values(to_hash(submitted['custom_field_values']))
    values['custom_field_values'] = custom_values if custom_values.present?
    values
  end

  class << self
    # The stored values as issue form params, e.g. [["issue[category_id]", "3"]].
    # Watchers are left out: the new issue form keeps them outside of the part
    # that Redmine refreshes, so they are added separately (see watcher_ids).
    def form_params(stored)
      stored = stringify(stored)
      params = []
      CORE_FIELDS.each do |field|
        next if field == 'watcher_user_ids' || !stored.key?(field)

        params.concat(param_pairs("issue[#{field}]", stored[field]))
      end
      stringify(stored['custom_field_values']).each do |id, value|
        next unless id.match?(/\A\d+\z/)

        params.concat(param_pairs("issue[custom_field_values][#{id}]", value))
      end
      params
    end

    def watcher_ids(stored)
      Array.wrap(stringify(stored)['watcher_user_ids']).map(&:to_s).grep(/\A\d+\z/)
    end

    # The value of a field as the template form shows it: a cleared field selects
    # the "none" option (or ticks "Clear") instead of "(no change)".
    def form_value(value, clear_value)
      return [clear_value] if value == []
      return clear_value if value == ''

      value
    end

    private

    def stringify(hash)
      hash = hash.to_unsafe_h if hash.respond_to?(:to_unsafe_h)
      hash.is_a?(Hash) ? hash.to_h.stringify_keys : {}
    end

    def param_pairs(name, value)
      if value.is_a?(Array)
        values = value.empty? ? [''] : value
        values.map { |v| ["#{name}[]", v.to_s] }
      else
        [[name, value.to_s]]
      end
    end
  end

  private

  def to_hash(value)
    value = value.to_unsafe_h if value.respond_to?(:to_unsafe_h)
    value.is_a?(Hash) ? value.to_h.stringify_keys : nil
  end

  def normalize_custom_values(submitted)
    return {} if submitted.nil?

    values = {}
    custom_fields.each do |field|
      key = field.id.to_s
      next unless submitted.key?(key)

      value = field.multiple? ? normalize_list(submitted[key]) : normalize_value(submitted[key])
      next if value.nil?
      next if value.present? && TYPED_FORMATS.include?(field.field_format) && !field.valid_field_value?(value)

      values[key] = value
    end
    values
  end

  # nil for "(no change)", '' to clear the field, otherwise the value
  def normalize_value(value)
    return nil if value.is_a?(Hash) || value.is_a?(Array)

    value = value.to_s
    return '' if CLEAR_VALUES.include?(value)
    return nil if value.strip.empty?

    value
  end

  # nil for "(no change)", [] to clear the field, otherwise the values
  def normalize_list(value)
    return nil if value.is_a?(Hash)

    values = Array.wrap(value).map(&:to_s)
    return [] if values.any? { |v| CLEAR_VALUES.include?(v) }

    values = values.reject { |v| v.strip.empty? }.uniq
    values.empty? ? nil : values
  end

  # Drops values that cannot be right for the field, such as a status that is not an id
  def validate_core_value(field, value)
    return value if value.nil? || value == '' || value == []

    case field
    when *ID_FIELDS
      value if value.match?(/\A\d+\z/)
    when 'assigned_to_id'
      value if value == 'me' || value.match?(/\A\d+\z/)
    when 'parent_issue_id'
      id = value.strip.delete_prefix('#')
      id if id.match?(/\A\d+\z/)
    when *DATE_FIELDS
      value if value.match?(/\A\d{4}-\d{2}-\d{2}\z/)
    when 'estimated_hours'
      value.strip if value.to_hours
    when 'is_private'
      value if %w[0 1].include?(value)
    when 'watcher_user_ids'
      ids = value.grep(/\A\d+\z/)
      ids.presence
    else
      value.strip
    end
  end
end
