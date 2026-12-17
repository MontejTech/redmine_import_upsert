# frozen_string_literal: true

module RedmineImportUpsert
  # Raised while resolving a row; turned into a failed row on the result page.
  class UpsertError < StandardError; end

  # Prepended to IssueImport (Redmine 6.0 / 6.1: IssueImport#build_object(row, item)).
  #
  # Per row:
  #   * "ID" column mapped and the cell filled  -> that issue is UPDATED (unknown / invisible id = row error)
  #   * else "match by Subject" ticked           -> the issue with that subject in the chosen project + tracker is
  #                                                 UPDATED (several matches = row error), none = created
  #   * otherwise                                -> core behaviour: a new issue is created
  #
  # Updates touch only the mapped columns. Project and tracker mappings are used for new rows and for the
  # Subject match only; they never move or re-type an existing issue.
  module IssueImportPatch
    TAG_CREATED   = 'upsert:created'
    TAG_UPDATED   = 'upsert:updated'
    TAG_UNCHANGED = 'upsert:unchanged'

    # mapping keys that "blank cells = clear the value" may empty
    CLEARABLE = %w[description category assigned_to fixed_version parent_issue_id
                   start_date due_date estimated_hours].freeze

    def upsert_enabled?
      mapping['issue_id'].present? || upsert_match_subject?
    end

    def upsert_match_subject?
      mapping['upsert_match_subject'] == '1'
    end

    def upsert_clear_blank?
      mapping['upsert_blank'] == 'clear'
    end

    def upsert_notes
      mapping['upsert_notes'].to_s.strip.presence
    end

    # {created:, updated:, unchanged:} counts of the saved rows (for the result page)
    def upsert_summary
      counts = saved_items.where(message: [TAG_CREATED, TAG_UPDATED, TAG_UNCHANGED]).group(:message).count
      {
        created: counts[TAG_CREATED].to_i,
        updated: counts[TAG_UPDATED].to_i,
        unchanged: counts[TAG_UNCHANGED].to_i
      }
    end

    private

    def build_object(row, item)
      return super unless upsert_enabled?

      target = upsert_find_target(row)
      if target
        upsert_update(target, row, item)
      else
        issue = super
        item.message = TAG_CREATED
        issue
      end
    rescue UpsertError => e
      upsert_failure(e.message)
    end

    # ---- finding the issue to update ------------------------------------------------------------

    def upsert_find_target(row)
      if (raw = row_value(row, 'issue_id'))
        id = raw.to_s.strip.delete_prefix('#')
        raise UpsertError, upsert_t(:upsert_error_invalid_id, value: raw) unless id.match?(/\A\d+\z/)

        issue = Issue.find_by(id: id.to_i)
        # same message for "does not exist" and "not visible": do not reveal hidden issues
        raise UpsertError, upsert_t(:upsert_error_not_found, id: id) unless issue&.visible?(user)

        return issue
      end

      upsert_find_by_subject(row) if upsert_match_subject?
    end

    def upsert_find_by_subject(row)
      subject = row_value(row, 'subject')
      return nil if subject.blank?

      raise UpsertError, upsert_t(:upsert_error_no_project) unless project

      tracker_id = upsert_tracker_id(row)
      raise UpsertError, upsert_t(:upsert_error_no_tracker) unless tracker_id

      key = upsert_key(subject)
      ids = Issue.visible(user).where(project_id: project.id, tracker_id: tracker_id).pluck(:id, :subject).
              select {|_, s| upsert_key(s) == key}.map(&:first).sort

      case ids.size
      when 0 then nil
      when 1 then Issue.find(ids.first)
      else
        raise UpsertError, upsert_t(:upsert_error_ambiguous, subject: subject, ids: ids.map {|i| "##{i}"}.join(', '))
      end
    end

    # compared in Ruby (not SQL) so that case/accents behave the same on every database
    def upsert_key(text)
      text.to_s.strip.gsub(/\s+/, ' ').downcase
    end

    def upsert_tracker_id(row)
      return tracker.id if tracker

      name = row_value(row, 'tracker')
      name && allowed_target_trackers.named(name).first&.id
    end

    # ---- updating -------------------------------------------------------------------------------

    def upsert_update(issue, row, item)
      unless issue.attributes_editable?(user)
        raise UpsertError, upsert_t(:upsert_error_not_editable, id: issue.id)
      end

      issue.init_journal(user)
      issue.notify = !!ActiveRecord::Type::Boolean.new.cast(settings['notifications'])

      before = upsert_snapshot(issue)
      issue.send :safe_attributes=, upsert_attributes(issue, row), user

      if before == upsert_snapshot(issue)
        item.message = TAG_UNCHANGED   # nothing differs: no journal is written (an empty journal is never saved)
      else
        issue.current_journal.notes = upsert_notes if upsert_notes
        item.message = TAG_UPDATED
      end
      issue
    end

    def upsert_snapshot(issue)
      [
        issue.attributes.dup,
        issue.parent_issue_id.to_s,
        issue.custom_field_values.map {|v| [v.custom_field_id, Array(v.value).map(&:to_s).reject(&:blank?)]}
      ]
    end

    # Attributes for the mapped columns only. Unknown names (status, priority, ...) are errors, never skipped silently.
    def upsert_attributes(issue, row)
      attrs = {}
      proj = issue.project

      upsert_assign(attrs, row, 'subject', 'subject')
      upsert_assign(attrs, row, 'description', 'description')
      upsert_assign(attrs, row, 'estimated_hours', 'estimated_hours')
      upsert_assign(attrs, row, 'done_ratio', 'done_ratio')
      upsert_assign(attrs, row, 'start_date', 'start_date', date: true)
      upsert_assign(attrs, row, 'due_date', 'due_date', date: true)

      upsert_assign(attrs, row, 'status', 'status_id') do |name|
        upsert_found(IssueStatus.named(name).first, 'status', name).id
      end
      upsert_assign(attrs, row, 'priority', 'priority_id') do |name|
        upsert_found(IssuePriority.active.named(name).first, 'priority', name).id
      end
      upsert_assign(attrs, row, 'category', 'category_id') do |name|
        category = proj.issue_categories.named(name).first
        if category.nil? && user.allowed_to?(:manage_categories, proj) && mapping['create_categories'] == '1'
          category = proj.issue_categories.build
          category.name = name
          category = nil unless category.save
        end
        upsert_found(category, 'category', name).id
      end
      upsert_assign(attrs, row, 'assigned_to', 'assigned_to_id') do |name|
        upsert_found(Principal.detect_by_keyword(issue.assignable_users, name), 'assigned_to', name).id
      end
      upsert_assign(attrs, row, 'fixed_version', 'fixed_version_id') do |name|
        version = proj.versions.named(name).first || proj.shared_versions.named(name).first
        if version.nil? && user.allowed_to?(:manage_versions, proj) && mapping['create_versions'] == '1'
          version = proj.versions.build
          version.name = name
          version = nil unless version.save
        end
        upsert_found(version, 'fixed_version', name).id
      end
      upsert_assign(attrs, row, 'parent_issue_id', 'parent_issue_id') do |value|
        unless value.start_with?('#')
          raise UpsertError, upsert_t(:upsert_error_parent_format, value: value)
        end

        value[1..]
      end
      if (value = row_value(row, 'is_private'))
        attrs['is_private'] = yes?(value) ? '1' : '0'
      end

      custom = {}
      issue.custom_field_values.each do |v|
        field = v.custom_field
        key = "cf_#{field.id}"
        next unless mapping[key].present?

        value = field.field_format == 'date' ? row_date(row, key) : row_value(row, key)
        if value
          resolved = field.value_from_keyword(value, issue)
          raise UpsertError, upsert_t(:upsert_error_unknown_value, field: field.name, value: value) if resolved.nil?

          custom[field.id.to_s] = resolved
        elsif upsert_clear_blank?
          custom[field.id.to_s] = ''
        end
      end
      attrs['custom_field_values'] = custom unless custom.empty?

      attrs
    end

    # Puts the cell of column `key` into attrs[attr] (through the optional block that resolves names to ids);
    # an empty cell is skipped, or, with "clear", emptied for the CLEARABLE columns.
    def upsert_assign(attrs, row, key, attr, date: false)
      value = date ? row_date(row, key) : row_value(row, key)
      if value
        attrs[attr] = block_given? ? yield(value) : value
      elsif upsert_clear_blank? && mapping[key].present? && CLEARABLE.include?(key)
        attrs[attr] = ''
      end
    end

    def upsert_found(record, field_key, value)
      record || raise(UpsertError, upsert_t(:upsert_error_unknown_value, field: lu(user, :"field_#{field_key}"), value: value))
    end

    # An issue whose save always fails with the given message: Import#run needs an object, saves it
    # and shows its errors on the result page.
    def upsert_failure(message)
      issue = Issue.new
      issue.define_singleton_method(:save) do |*|
        errors.add(:base, message)
        false
      end
      issue
    end

    def upsert_t(key, options = {})
      lu(user, key, options)
    end
  end
end
