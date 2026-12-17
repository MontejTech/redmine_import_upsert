# frozen_string_literal: true

require File.expand_path('lib/redmine_import_upsert/issue_import_patch', __dir__)

Redmine::Plugin.register :redmine_import_upsert do
  name 'Redmine Import Upsert'
  author 'Dipak Mali - Montej Tech LLP'
  description 'Issue CSV import that updates existing issues (by ID, or by Subject) and creates the rest'
  version '0.1.0'
  requires_redmine version_or_higher: '6.0.0'
end

# Redmine 6 runs every plugin's init.rb inside its own to_prepare block (PluginLoader), so the patch is applied
# directly here: it runs again after each code reload. A nested to_prepare would never fire.
unless IssueImport.included_modules.include?(RedmineImportUpsert::IssueImportPatch)
  IssueImport.prepend RedmineImportUpsert::IssueImportPatch
end

# Header "#" (the ID column of Redmine's own CSV export) or "issue_id" is mapped automatically
IssueImport::AUTO_MAPPABLE_FIELDS['issue_id'] = 'label_upsert_issue_id_column'
