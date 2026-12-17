# frozen_string_literal: true

require_relative '../test_helper'

class ImportsUpsertViewsTest < Redmine::ControllerTest
  tests ImportsController

  fixtures :projects, :users, :email_addresses, :user_preferences, :roles, :members, :member_roles,
           :issues, :issue_statuses, :trackers, :projects_trackers, :enumerations, :issue_categories,
           :enabled_modules, :workflows, :custom_fields, :custom_values, :custom_fields_trackers,
           :custom_fields_projects, :versions

  def setup
    Role.find(1).add_permission! :import_issues
    @request.session[:user_id] = 2
  end

  def new_import(csv)
    import = IssueImport.new
    import.user_id = 2
    import.file = StringIO.new(csv)
    import.set_default_settings
    import.save!
    import
  end

  def test_mapping_page_has_upsert_box_and_automaps_hash_header
    import = new_import("#,Subject\n1,Hello\n")
    get :mapping, params: {id: import.to_param}
    assert_response :success
    assert_select 'select#import_mapping_issue_id'
    assert_select 'input#import_mapping_upsert_match_subject[type=checkbox]'
    assert_select 'select#import_mapping_upsert_blank option', 2
    assert_select 'select#import_mapping_issue_id option[selected=selected]', text: '#'
    assert_select 'fieldset#relations-mapping, #relations-mapping'   # core part still rendered
  end

  def test_result_page_shows_summary
    import = new_import("#,Subject\n1,Renamed once\n,Created row\n")
    import.settings['mapping'] = {'project_id' => '1', 'tracker' => 'value:1', 'issue_id' => '0', 'subject' => '1'}
    import.save!
    import.run
    get :show, params: {id: import.to_param}
    assert_response :success
    assert_select 'p.upsert-summary', text: /1 created, 1 updated, 0 unchanged/
  end
end
