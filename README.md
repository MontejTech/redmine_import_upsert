# Redmine Import Upsert

Adds update-by-ID to Redmine's **Issues → Import CSV** (written against Redmine 6.1-stable, requires 6.0+).
Same upload / mapping / result screens as core, plus an **Update existing issues** box on the mapping page.

| Row | Result |
|---|---|
| ID column mapped, cell filled, issue exists and is visible | that issue is **updated** |
| ID cell filled but unknown / invisible / not editable | row **rejected** with a message, nothing created |
| ID cell empty (or no ID column mapped) | new issue **created** (core behaviour) |
| "Match by subject" ticked, no ID | issue with the same subject in the chosen project + tracker is **updated**; none = created; several = row rejected |

Typical use (price lists): export the masters from the issue list with the `#` column, edit the prices, import with
`#` mapped to **ID** and only `Subject` + the price custom field mapped. Nothing else is touched.

## Install

```bash
cd <redmine>/plugins
git clone https://github.com/MontejTech/redmine_import_upsert.git redmine_import_upsert   # the folder name must be redmine_import_upsert
# restart Redmine (no migrations)
```

## Behaviour details

- **Only mapped columns are written.** Unmapped fields keep their values.
- **Empty cells**: *keep the current value* (default) or *clear the value* (description, category, assignee, target version,
  parent, dates, estimated time, custom fields).
- **Project and tracker** (top of the mapping page) apply to new rows and to the subject match. They never move or re-type an existing issue.
- **Subject match** ignores case and repeated/edge whitespace.
- **Names must resolve** (status, priority, category, assignee, version, list custom fields): an unknown name rejects the row
  instead of silently skipping the change. Category/version are created only with the core "create missing values" tick and permission.
- **Parent** on an updated row must be `#ID`.
- **Permissions** are those of the web form: the user must be allowed to edit the issue, and workflow rules / read-only fields apply
  (read-only custom fields are ignored, as in the form).
- **Journal**: an update writes a normal history entry only if something changed; identical values write nothing (an unchanged price keeps
  its "last changed" history). Optional *Note on updated issues* is added to those entries.
- Result page shows `N created, N updated, N unchanged`.
- Header `#` or `issue_id` in the CSV is mapped to ID automatically.
- Texts are English only for now; add `config/locales/<lang>.yml` for others.

## Maintenance note

The plugin prepends to `IssueImport#build_object` and overrides two core views, `imports/_issues_mapping` and `imports/show`
(copies of 6.1-stable with one block added each). After a Redmine upgrade re-check those two files and run the tests:

```bash
bin/rails test plugins/redmine_import_upsert/test
```

Last verified: 8 tests green on the official `redmine:6` Docker image (Redmine 6.1.6, sqlite).

## License

MIT, see [LICENSE](LICENSE). Note: `app/views/imports/_issues_mapping.html.erb` and `show.html.erb` are modified copies of Redmine core views (GPL v2), so those two files stay under Redmine's own license.
