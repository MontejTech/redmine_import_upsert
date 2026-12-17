# frozen_string_literal: true

require_relative '../test_helper'

class IssueImportUpsertTest < ActiveSupport::TestCase
  fixtures :projects, :users, :email_addresses, :user_preferences, :roles, :members, :member_roles,
           :issues, :issue_statuses, :trackers, :projects_trackers, :enumerations, :issue_categories,
           :enabled_modules, :workflows, :custom_fields, :custom_values, :custom_fields_trackers,
           :custom_fields_projects, :versions, :journals, :journal_details

  def setup
    User.current = nil
    Role.find(1).add_permission! :import_issues
  end

  # csv: text of the file; mapping: column mapping, values are column indexes
  def run_import(csv, mapping)
    import = IssueImport.new
    import.user_id = 2   # jsmith, Manager of project 1
    import.file = StringIO.new(csv)
    import.set_default_settings
    import.settings['mapping'] = {'project_id' => '1', 'tracker' => 'value:1'}.merge(mapping)
    import.save!
    import.run
    import
  end

  def test_id_column_updates_existing_issue_and_blank_id_creates
    csv = "#,Subject\n1,Renamed by import\n,Brand new issue\n"
    assert_difference 'Issue.count', 1 do
      import = run_import(csv, 'issue_id' => '0', 'subject' => '1')
      assert_equal({created: 1, updated: 1, unchanged: 0}, import.upsert_summary)
    end
    assert_equal 'Renamed by import', Issue.find(1).subject
    assert Issue.exists?(subject: 'Brand new issue')
  end

  def test_unknown_id_is_an_error_and_creates_nothing
    assert_no_difference 'Issue.count' do
      import = run_import("#,Subject\n999999,Ghost\n", 'issue_id' => '0', 'subject' => '1')
      assert_equal 1, import.unsaved_items.count
      assert_include '999999', import.unsaved_items.first.message
    end
  end

  def test_match_by_subject_updates_instead_of_duplicating
    csv = "Subject,Done\nCannot print recipes,50\n"
    assert_no_difference 'Issue.count' do
      run_import(csv, 'subject' => '0', 'done_ratio' => '1', 'upsert_match_subject' => '1')
    end
    assert_equal 50, Issue.find(1).done_ratio
  end

  def test_same_values_write_no_journal
    csv = "#,Subject\n1,#{Issue.find(1).subject}\n"
    assert_no_difference 'Journal.count' do
      import = run_import(csv, 'issue_id' => '0', 'subject' => '1', 'upsert_notes' => 'x')
      assert_equal 1, import.upsert_summary[:unchanged]
    end
  end

  def test_update_writes_journal_with_note
    assert_difference 'Journal.count', 1 do
      run_import("#,Subject\n1,Another subject\n", 'issue_id' => '0', 'subject' => '1', 'upsert_notes' => 'prices')
    end
    assert_equal 'prices', Issue.find(1).journals.last.notes
  end

  def test_without_id_mapping_core_behaviour_is_unchanged
    assert_difference 'Issue.count', 1 do
      run_import("Subject\nPlain create\n", 'subject' => '0')
    end
  end
end
